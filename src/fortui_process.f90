module fortui_process
    !! Programs as owned asynchronous requests, and programs that take over
    !! the terminal for a while (an editor). The application keeps the request
    !! value and looks at it in its frames, as with network requests:
    !!
    !!     call process_start(log, [character(16) :: "git", "log", "--oneline"])
    !!     ...
    !!     if (process_poll(log)) then           ! true in the frame it ended
    !!         if (log%status == PROCESS_DONE) call show(log%output)
    !!     end if
    !!
    !! Output arrives in `output` and `errors` while the program runs, so a
    !! frame can show progress; a thread collects it and wakes the event loop.
    !! Arguments are passed without a shell, each with trailing blanks removed.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_associated, c_f_pointer, c_f_procpointer, &
        c_funptr, c_loc
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_parallel, only: background_t, background_start, background_wait, lock_t, &
        lock_take, lock_give
    use fortstd_program, only: job_t, program_t, program_result_t, queue_t, event_t, &
        program_start, program_stop, program_close, program_result, program_run, pipe_close, &
        queue_open, queue_close, queue_read, queue_write, queue_program, queue_wait, queue_wake, &
        STREAM_NOTHING, STREAM_SAME, STREAM_PIPE, EVENT_DATA, EVENT_CLOSED, EVENT_WRITTEN, &
        EVENT_ENDED, EVENT_WOKEN
    use fortstd_status, only: status_t
    use fortstd_string, only: builder_t
    use fortstd_system, only: folder_open, folder_close
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_core, only: ui_wake_after, ui_waker, ui_request_frame
    implicit none
    private

    integer, parameter, public :: PROCESS_IDLE = 0, PROCESS_RUNNING = 1, PROCESS_DONE = 2, &
        PROCESS_FAILED = 3, PROCESS_CANCELLED = 4

    type, public :: process_t
        !> PROCESS_RUNNING until it ends; PROCESS_DONE with `exit_code` (128 +
        !! signal when killed), PROCESS_FAILED with `message` when it could not
        !! start.
        integer :: status = PROCESS_IDLE
        integer :: exit_code = 0
        character(:), allocatable :: output, errors, message
        type(running_t), pointer, private :: running => null()
    end type process_t

    abstract interface
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    !! The thread alone uses the program and what comes with it. Both sides use
    !! what stands below the lock.
    type :: running_t
        type(background_t) :: background
        type(program_t) :: program
        type(queue_t) :: queue
        procedure(wake_t), pointer, nopass :: wake => null()
        type(lock_t) :: lock
        type(builder_t) :: output, errors    ! not yet taken
        logical :: ended = .false.
        integer :: exit_code = 0
    end type running_t

    public :: process_start, process_poll, process_cancel, process_wait, process_run
    public :: ui_run_external

    ! How long a host without wake-ups waits before looking again.
    real, parameter :: POLL_SECONDS = 0.02
    integer, parameter :: OUTPUT = 1, ERRORS = 2, INPUT_WRITTEN = 3, PROGRAM_ENDS = 4

contains

    subroutine describe(job, args, status, cwd)
        !! The program with its arguments, and the open folder it starts in.
        type(job_t), intent(out) :: job
        character(*), intent(in) :: args(:)
        type(status_t), intent(out) :: status
        character(*), intent(in), optional :: cwd
        integer :: k
        job%program = trim(args(1))
        do k = 2, size(args)
            call job%arguments%push(trim(args(k)))
        end do
        if (.not. present(cwd)) return
        if (len(cwd) == 0) return
        call folder_open(job%folder, cwd, status)
        ! as a shell in that folder finds it
        if (scan(job%program, '/') > 1) job%program = cwd//'/'//job%program
    end subroutine describe

    subroutine process_start(p, args, cwd, input)
        !! Start `args` (the program, then its arguments) in `cwd` (default: the
        !! current directory) with `input` on its standard input (default:
        !! none). A request still running with the same value is cancelled.
        type(process_t), intent(inout) :: p
        character(*), intent(in) :: args(:)
        character(*), intent(in), optional :: cwd, input
        type(job_t) :: job
        type(status_t) :: status, closing
        type(c_funptr) :: wake

        call process_cancel(p)
        p%output = ""
        p%errors = ""
        p%message = ""
        p%exit_code = 0
        p%status = PROCESS_FAILED
        if (size(args) < 1) then
            p%message = "no program"
            return
        end if
        call describe(job, args, status, cwd)
        if (present(input)) job%input%kind = STREAM_PIPE
        job%output%kind = STREAM_PIPE
        job%error%kind = STREAM_PIPE
        allocate (p%running)
        associate (r => p%running)
            if (status%ok()) call queue_open(r%queue, status)
            if (status%ok()) call program_start(r%program, job, status)
            if (present(cwd)) call folder_close(job%folder, closing)
            if (status%ok()) call queue_read(r%queue, r%program%output, OUTPUT, status)
            if (status%ok()) call queue_read(r%queue, r%program%error, ERRORS, status)
            if (status%ok()) call queue_program(r%queue, r%program, PROGRAM_ENDS, status)
            if (status%ok() .and. present(input)) &
                call queue_write(r%queue, r%program%input, input, INPUT_WRITTEN, status)
            if (.not. status%ok()) then
                p%message = "cannot start " // trim(args(1)) // ": " // status%message
                call program_close(r%program, closing)
                call queue_close(r%queue, closing)
                deallocate (p%running)
                return
            end if
            wake = ui_waker()
            if (c_associated(wake)) call c_f_procpointer(wake, r%wake)
            call background_start(r%background, attend, c_loc(p%running))
        end associate
        p%status = PROCESS_RUNNING
        if (no_waker()) call ui_wake_after(POLL_SECONDS)
    end subroutine process_start

    recursive subroutine attend(context)
        !! Collects the output until the program and both of its outputs end.
        type(c_ptr), intent(in) :: context
        type(running_t), pointer :: r
        type(event_t) :: event
        type(program_result_t) :: result
        type(status_t) :: status, ignored
        integer(int64) :: patience
        integer :: open

        call c_f_pointer(context, r)
        open = 3
        patience = huge(patience)
        do while (open > 0)
            call queue_wait(r%queue, event, status, patience)
            if (.not. status%ok()) exit
            select case (event%kind)
            case (EVENT_DATA)
                call lock_take(r%lock)
                if (event%tag == OUTPUT) call r%output%add(event%text)
                if (event%tag == ERRORS) call r%errors%add(event%text)
                call lock_give(r%lock)
                if (associated(r%wake)) call r%wake()
            case (EVENT_WRITTEN, EVENT_CLOSED)
                if (event%tag == INPUT_WRITTEN) then
                    call pipe_close(r%program%input, ignored)
                else
                    open = open - 1
                end if
            case (EVENT_ENDED)
                open = open - 1
            case (EVENT_WOKEN)
                ! It may still remove its temporary files, but not refuse.
                call program_stop(r%program, ignored, politely=.true.)
                patience = 2000000000_int64
            case default
                call program_stop(r%program, ignored)
            end select
        end do
        call program_result(r%program, result, status)
        call lock_take(r%lock)
        r%exit_code = merge(result%exit_code, -1, status%ok())
        r%ended = .true.
        call lock_give(r%lock)
        if (associated(r%wake)) call r%wake()
    end subroutine attend

    logical function process_poll(p) result(finished)
        !! Collect what arrived; true in the frame in which the program ended.
        type(process_t), intent(inout) :: p

        finished = .false.
        if (p%status /= PROCESS_RUNNING) return
        call collect(p, finished)
        if (.not. finished) then
            if (no_waker()) call ui_wake_after(POLL_SECONDS)
            return
        end if
        call release(p)
        p%status = PROCESS_DONE
    end function process_poll

    subroutine process_wait(p)
        !! Block until the program ended and its output is collected.
        type(process_t), intent(inout) :: p
        if (p%status /= PROCESS_RUNNING) return
        call background_wait(p%running%background)
        if (process_poll(p)) continue
    end subroutine process_wait

    subroutine process_cancel(p)
        !! End a running program and its children; their output so far stays.
        type(process_t), intent(inout) :: p
        type(status_t) :: status
        logical :: ended
        if (p%status /= PROCESS_RUNNING) return
        call queue_wake(p%running%queue, status)
        call background_wait(p%running%background)
        call collect(p, ended)
        call release(p)
        p%status = PROCESS_CANCELLED
    end subroutine process_cancel

    subroutine process_run(args, output, exit_code, cwd, input, errors)
        !! Run `args` and wait: its output and exit code (-1: could not start).
        character(*), intent(in) :: args(:)
        character(len=:), allocatable, intent(out) :: output
        integer, intent(out) :: exit_code
        character(*), intent(in), optional :: cwd, input
        character(len=:), allocatable, intent(out), optional :: errors
        type(process_t) :: p
        call process_start(p, args, cwd, input)
        call process_wait(p)
        output = p%output
        if (present(errors)) errors = p%errors
        exit_code = p%exit_code
        if (p%status /= PROCESS_DONE) exit_code = -1
    end subroutine process_run

    subroutine collect(p, ended)
        type(process_t), intent(inout) :: p
        logical, intent(out) :: ended
        associate (r => p%running)
            call lock_take(r%lock)
            p%output = p%output // r%output%str()
            p%errors = p%errors // r%errors%str()
            call r%output%clear()
            call r%errors%clear()
            ended = r%ended
            p%exit_code = r%exit_code
            call lock_give(r%lock)
        end associate
    end subroutine collect

    subroutine release(p)
        type(process_t), intent(inout) :: p
        type(status_t) :: ignored
        call background_wait(p%running%background)
        call queue_close(p%running%queue, ignored)
        call program_close(p%running%program, ignored)
        deallocate (p%running)
    end subroutine release

    logical function no_waker()
        no_waker = .not. c_associated(ui_waker())
    end function no_waker

    subroutine ui_run_external(args, exit_code, cwd)
        !! Run `args` on the terminal and wait (an editor, a pager): a terminal
        !! backend hands the terminal over meanwhile and redraws after. The
        !! exit code; 127 when it could not start, -1 on failure.
        character(*), intent(in) :: args(:)
        integer, intent(out) :: exit_code
        character(*), intent(in), optional :: cwd
        type(fortui_context_t), pointer :: ctx
        type(job_t) :: job
        type(program_result_t) :: result
        type(status_t) :: status, closing
        logical :: ok

        exit_code = -1
        if (size(args) < 1) return
        ctx => get_default_context()
        if (associated(ctx)) then
            if (ctx%initialized) call ctx%backend%suspend()
        end if
        call describe(job, args, status, cwd)
        job%input%kind = STREAM_SAME
        job%terminal = .true.
        job%leave_descendants = .true.
        exit_code = 127
        if (status%ok()) call program_run(job, result, status)
        if (status%ok()) exit_code = result%exit_code
        if (present(cwd)) call folder_close(job%folder, closing)
        if (associated(ctx)) then
            if (ctx%initialized) then
                ok = ctx%backend%resume()
                if (.not. ok) ctx%should_quit = .true.
            end if
        end if
        call ui_request_frame()
    end subroutine ui_run_external

end module fortui_process
