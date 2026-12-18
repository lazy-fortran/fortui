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
    use, intrinsic :: iso_c_binding, only: c_ptr, c_null_ptr, c_associated, c_int, c_long, &
        c_char, c_funptr, c_null_char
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
        type(c_ptr) :: handle = c_null_ptr
    end type process_t

    public :: process_start, process_poll, process_cancel, process_wait, process_run
    public :: ui_run_external

    ! How long a host without wake-ups waits before looking again.
    real, parameter :: POLL_SECONDS = 0.02
    integer(c_long), parameter :: CHUNK = 65536

    interface
        type(c_ptr) function c_start(args, nargs, cwd, input, ninput, wake) &
                bind(C, name="fortui_process_start")
            import :: c_ptr, c_char, c_int, c_long, c_funptr
            character(kind=c_char), intent(in) :: args(*), cwd(*), input(*)
            integer(c_int), value :: nargs
            integer(c_long), value :: ninput
            type(c_funptr), value :: wake
        end function c_start
        integer(c_int) function c_status(handle) bind(C, name="fortui_process_status")
            import :: c_ptr, c_int
            type(c_ptr), value :: handle
        end function c_status
        integer(c_long) function c_take(handle, stream, dst, cap) &
                bind(C, name="fortui_process_take")
            import :: c_ptr, c_int, c_long, c_char
            type(c_ptr), value :: handle
            integer(c_int), value :: stream
            character(kind=c_char), intent(out) :: dst(*)
            integer(c_long), value :: cap
        end function c_take
        subroutine c_cancel(handle) bind(C, name="fortui_process_cancel")
            import :: c_ptr
            type(c_ptr), value :: handle
        end subroutine c_cancel
        subroutine c_join(handle) bind(C, name="fortui_process_join")
            import :: c_ptr
            type(c_ptr), value :: handle
        end subroutine c_join
        subroutine c_free(handle) bind(C, name="fortui_process_free")
            import :: c_ptr
            type(c_ptr), value :: handle
        end subroutine c_free
        integer(c_int) function c_run_attached(args, nargs, cwd) &
                bind(C, name="fortui_process_run_attached")
            import :: c_char, c_int
            character(kind=c_char), intent(in) :: args(*), cwd(*)
            integer(c_int), value :: nargs
        end function c_run_attached
    end interface

contains

    function packed(args) result(s)
        !! The arguments, each ended by a NUL byte.
        character(*), intent(in) :: args(:)
        character(len=:), allocatable :: s
        integer :: k
        s = ""
        do k = 1, size(args)
            s = s // trim(args(k)) // c_null_char
        end do
    end function packed

    subroutine process_start(p, args, cwd, input)
        !! Start `args` (the program, then its arguments) in `cwd` (default: the
        !! current directory) with `input` on its standard input (default:
        !! none). A request still running with the same value is cancelled.
        type(process_t), intent(inout) :: p
        character(*), intent(in) :: args(:)
        character(*), intent(in), optional :: cwd, input
        character(len=:), allocatable :: dir, in
        integer(c_long) :: nin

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
        dir = c_null_char
        if (present(cwd)) dir = cwd // c_null_char
        in = c_null_char
        nin = -1
        if (present(input)) then
            in = input // c_null_char
            nin = len(input, kind=c_long)
        end if
        p%handle = c_start(packed(args), size(args, kind=c_int), dir, in, nin, ui_waker())
        if (.not. c_associated(p%handle)) then
            p%message = "cannot start " // trim(args(1))
            return
        end if
        p%status = PROCESS_RUNNING
        if (no_waker()) call ui_wake_after(POLL_SECONDS)
    end subroutine process_start

    logical function process_poll(p) result(finished)
        !! Collect what arrived; true in the frame in which the program ended.
        type(process_t), intent(inout) :: p
        integer(c_int) :: status

        finished = .false.
        if (p%status /= PROCESS_RUNNING) return
        status = c_status(p%handle)
        ! Output is complete once the status is known, so take it after.
        call collect(p)
        if (status < 0) then
            if (no_waker()) call ui_wake_after(POLL_SECONDS)
            return
        end if
        call c_free(p%handle)
        p%handle = c_null_ptr
        p%exit_code = int(status)
        p%status = PROCESS_DONE
        finished = .true.
    end function process_poll

    subroutine process_wait(p)
        !! Block until the program ended and its output is collected.
        type(process_t), intent(inout) :: p
        if (p%status /= PROCESS_RUNNING) return
        call c_join(p%handle)
        if (process_poll(p)) continue
    end subroutine process_wait

    subroutine process_cancel(p)
        !! End a running program and its children; their output so far stays.
        type(process_t), intent(inout) :: p
        if (p%status /= PROCESS_RUNNING) return
        call c_cancel(p%handle)
        call c_join(p%handle)
        call collect(p)
        call c_free(p%handle)
        p%handle = c_null_ptr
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

    subroutine collect(p)
        type(process_t), intent(inout) :: p
        call take(p%handle, 1, p%output)
        call take(p%handle, 2, p%errors)
    end subroutine collect

    subroutine take(handle, stream, into)
        type(c_ptr), intent(in) :: handle
        integer, intent(in) :: stream
        character(len=:), allocatable, intent(inout) :: into
        character(kind=c_char, len=CHUNK) :: buf
        integer(c_long) :: n
        do
            n = c_take(handle, int(stream, c_int), buf, CHUNK)
            if (n <= 0) exit
            into = into // buf(1:n)
        end do
    end subroutine take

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
        character(len=:), allocatable :: dir
        logical :: ok

        exit_code = -1
        if (size(args) < 1) return
        dir = c_null_char
        if (present(cwd)) dir = cwd // c_null_char
        ctx => get_default_context()
        if (associated(ctx)) then
            if (ctx%initialized) call ctx%backend%suspend()
        end if
        exit_code = int(c_run_attached(packed(args), size(args, kind=c_int), dir))
        if (associated(ctx)) then
            if (ctx%initialized) then
                ok = ctx%backend%resume()
                if (.not. ok) ctx%should_quit = .true.
            end if
        end if
        call ui_request_frame()
    end subroutine ui_run_external

end module fortui_process
