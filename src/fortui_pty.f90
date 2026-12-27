module fortui_pty
    !! A program in a terminal that this program draws. A thread takes the
    !! output, so the program never waits while the host draws, passes keys on
    !! and wakes the event loop of the host.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_funptr, c_associated, c_f_pointer, &
        c_f_procpointer, c_loc
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_parallel, only: background_t, background_start, background_wait, lock_t, &
        lock_take, lock_give
    use fortstd_program, only: job_t, program_t, program_result_t, queue_t, event_t, &
        terminal_size_t, program_start, program_stop, program_close, program_result, &
        program_resize, queue_open, queue_close, queue_read, queue_write, queue_program, &
        queue_wait, queue_wake, environment_copy, environment_set, EVENT_NONE, EVENT_DATA, &
        EVENT_CLOSED, EVENT_WRITTEN, EVENT_ENDED, EVENT_WOKEN
    use fortstd_status, only: status_t
    use fortstd_system, only: folder_open, folder_close, time_sleep, time_steady, system_can, &
        CAN_USE_TERMINAL
    implicit none
    private

    public :: pty_t, pty_available, pty_start, pty_end, pty_take, pty_write, pty_resize

    abstract interface
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    type :: pty_t
        type(running_t), pointer, private :: running => null()
    contains
        procedure :: is_open => pty_is_open
    end type pty_t

    !! The thread alone uses the queue and, until it has ended, the program,
    !! except for its size. Both sides use what stands below the lock.
    type :: running_t
        type(background_t) :: background
        type(program_t) :: program
        type(queue_t) :: queue
        procedure(wake_t), pointer, nopass :: wake => null()
        type(lock_t) :: lock
        character(len=:), allocatable :: output     ! not yet taken, the first `n` bytes
        integer :: n = 0
        character(len=:), allocatable :: keys       ! not yet passed on
        logical :: is_waiting = .true.      ! the host has taken everything
        logical :: is_closing = .false.
        logical :: has_ended = .false.
        integer :: exit_code = 0
    end type running_t

    integer, parameter :: SCREEN = 1, KEYS_WRITTEN = 2, PROGRAM_ENDS = 3
    integer, parameter :: LARGEST = 8 * 1024 * 1024     ! of the output that waits
    integer(int64), parameter :: SECOND = 1000000000_int64

contains

    logical function pty_available()
        pty_available = system_can(CAN_USE_TERMINAL)
    end function pty_available

    logical function pty_is_open(self)
        class(pty_t), intent(in) :: self
        pty_is_open = associated(self%running)
    end function pty_is_open

    subroutine pty_start(p, args, size, cwd, status, wake)
        !! Starts `args` (the program, then its arguments, trailing blanks
        !! removed) in the folder `cwd` ("": the current one). `wake` is called
        !! from the thread when output arrives after pty_take found none.
        type(pty_t), intent(inout) :: p
        character(*), intent(in) :: args(:), cwd
        type(terminal_size_t), intent(in) :: size
        type(status_t), intent(out) :: status
        type(c_funptr), intent(in), optional :: wake
        type(job_t) :: job
        type(status_t) :: ignored
        integer :: k
        call pty_end(p)
        job%program = trim(args(1))
        do k = 2, ubound(args, 1)
            call job%arguments%push(trim(args(k)))
        end do
        if (len_trim(cwd) > 0) then
            call folder_open(job%folder, trim(cwd), status)
            if (.not. status%ok()) return
            ! as a shell in that folder finds it
            if (scan(job%program, "/") > 1) job%program = trim(cwd) // "/" // job%program
        end if
        allocate (job%environment)
        call environment_copy(job%environment)
        call environment_set(job%environment, "TERM", "xterm-256color")
        call environment_set(job%environment, "COLORTERM", "truecolor")
        call environment_set(job%environment, "TERM_PROGRAM", "fortterm")
        job%new_terminal = size
        ! as in every terminal, `nohup` works
        job%leave_descendants = .true.
        allocate (p%running)
        associate (r => p%running)
            r%keys = ""
            allocate (character(len=65536) :: r%output)
            call queue_open(r%queue, status)
            if (status%ok()) call program_start(r%program, job, status)
            if (len_trim(cwd) > 0) call folder_close(job%folder, ignored)
            if (status%ok()) call queue_read(r%queue, r%program%output, SCREEN, status)
            if (status%ok()) call queue_program(r%queue, r%program, PROGRAM_ENDS, status)
            if (.not. status%ok()) then
                call queue_close(r%queue, ignored)
                call program_close(r%program, ignored)
                deallocate (p%running)
                return
            end if
            if (present(wake)) then
                if (c_associated(wake)) call c_f_procpointer(wake, r%wake)
            end if
            call background_start(r%background, attend, c_loc(p%running))
        end associate
    end subroutine pty_start

    recursive subroutine attend(context)
        type(c_ptr), intent(in) :: context
        type(running_t), pointer :: r
        type(event_t) :: event
        type(program_result_t) :: result
        type(status_t) :: status, ignored
        integer(int64) :: deadline
        logical :: has_program, has_screen, is_writing, is_told

        call c_f_pointer(context, r)
        has_program = .true.
        has_screen = .true.
        is_writing = .false.
        is_told = .false.
        deadline = huge(deadline)
        do while (has_program .or. has_screen)
            call queue_wait(r%queue, event, status, max(0_int64, deadline - time_steady()))
            if (.not. status%ok()) exit
            select case (event%kind)
            case (EVENT_DATA)
                call keep(r, event%text)
            case (EVENT_ENDED)
                has_program = .false.
                ! what it wrote last. A child may keep the screen open
                deadline = time_steady() + SECOND / 4
            case (EVENT_CLOSED)
                if (event%tag == SCREEN) has_screen = .false.
                if (event%tag == KEYS_WRITTEN) is_writing = .false.
            case (EVENT_WRITTEN)
                is_writing = .false.
            case (EVENT_NONE)
                if (.not. has_program) exit
                call program_stop(r%program, ignored)
                deadline = huge(deadline)
            end select
            if (event%kind == EVENT_WOKEN .or. event%tag == KEYS_WRITTEN) call pass_keys()
        end do
        if (has_program) call program_stop(r%program, ignored)
        call program_result(r%program, result, status, wait=.true.)
        call lock_take(r%lock)
        r%exit_code = merge(result%exit_code, -1, status%ok())
        r%has_ended = .true.
        call lock_give(r%lock)
        if (associated(r%wake)) call r%wake()

    contains

        subroutine pass_keys()
            character(len=:), allocatable :: text
            logical :: is_closing
            call lock_take(r%lock)
            is_closing = r%is_closing
            text = ""
            if (.not. is_writing) then
                call move_alloc(r%keys, text)
                r%keys = ""
            end if
            call lock_give(r%lock)
            if (len(text) > 0) then
                call queue_write(r%queue, r%program%input, text, KEYS_WRITTEN, ignored)
                is_writing = ignored%ok()
            end if
            if (.not. is_closing .or. is_told) return
            is_told = .true.
            call program_stop(r%program, ignored, politely=.true.)
            if (has_program) deadline = time_steady() + 2 * SECOND
        end subroutine pass_keys
    end subroutine attend

    subroutine keep(r, text)
        type(running_t), intent(inout) :: r
        character(*), intent(in) :: text
        character(len=:), allocatable :: grown
        logical :: wakes
        do
            call lock_take(r%lock)
            if (r%n < LARGEST .or. r%is_closing) exit
            call lock_give(r%lock)
            call time_sleep(SECOND / 1000)
        end do
        if (r%is_closing) r%n = 0
        if (r%n + len(text) > len(r%output)) then
            allocate (character(len=2 * (r%n + len(text))) :: grown)
            grown(1:r%n) = r%output(1:r%n)
            call move_alloc(grown, r%output)
        end if
        r%output(r%n + 1:r%n + len(text)) = text
        r%n = r%n + len(text)
        wakes = r%is_waiting
        r%is_waiting = .false.
        call lock_give(r%lock)
        if (wakes .and. associated(r%wake)) call r%wake()
    end subroutine keep

    subroutine pty_take(p, bytes, n, has_ended, exit_code)
        !! All output so far, the first `n` of `bytes`, which is reused. After
        !! the last output `has_ended` tells that the program has ended.
        type(pty_t), intent(inout) :: p
        character(len=:), allocatable, intent(inout) :: bytes
        integer, intent(out) :: n, exit_code
        logical, intent(out) :: has_ended
        character(len=:), allocatable :: full
        n = 0
        exit_code = -1
        has_ended = .false.
        if (.not. allocated(bytes)) allocate (character(len=65536) :: bytes)
        if (.not. associated(p%running)) return
        associate (r => p%running)
            call lock_take(r%lock)
            n = r%n
            if (n > 0) then
                call move_alloc(r%output, full)
                call move_alloc(bytes, r%output)
                call move_alloc(full, bytes)
                r%n = 0
            else
                r%is_waiting = .true.
                has_ended = r%has_ended
                exit_code = r%exit_code
            end if
            call lock_give(r%lock)
        end associate
    end subroutine pty_take

    subroutine pty_write(p, text)
        !! Bytes to the program as if typed.
        type(pty_t), intent(inout) :: p
        character(*), intent(in) :: text
        type(status_t) :: ignored
        if (.not. associated(p%running) .or. len(text) == 0) return
        call lock_take(p%running%lock)
        p%running%keys = p%running%keys // text
        call lock_give(p%running%lock)
        call queue_wake(p%running%queue, ignored)
    end subroutine pty_write

    subroutine pty_resize(p, size)
        type(pty_t), intent(in) :: p
        type(terminal_size_t), intent(in) :: size
        type(status_t) :: ignored
        if (associated(p%running)) call program_resize(p%running%program, size, ignored)
    end subroutine pty_resize

    subroutine pty_end(p)
        !! Tells the program that its terminal closes and waits for its end,
        !! after two seconds without its consent.
        type(pty_t), intent(inout) :: p
        type(status_t) :: ignored
        if (.not. associated(p%running)) return
        call lock_take(p%running%lock)
        p%running%is_closing = .true.
        call lock_give(p%running%lock)
        call queue_wake(p%running%queue, ignored)
        call background_wait(p%running%background)
        call queue_close(p%running%queue, ignored)
        call program_close(p%running%program, ignored)
        deallocate (p%running)
    end subroutine pty_end

end module fortui_pty
