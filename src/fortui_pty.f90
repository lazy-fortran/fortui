module fortui_pty
    !! A program in a terminal that this program draws. A thread takes the
    !! output, so the program never waits while the host draws, passes keys on
    !! and wakes the event loop of the host. On a system without threads the
    !! calls of the host do its work, and its own wait has to end when a queue
    !! of the program is ready.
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

    public :: pty_t, pty_available, pty_start, pty_end, pty_take, pty_has_news, pty_write, pty_resize

    abstract interface
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    type :: pty_t
        type(running_t), pointer, private :: running => null()
    contains
        procedure :: is_open => pty_is_open
    end type pty_t

    !! The thread alone uses what stands above the lock, until it has ended,
    !! except for the size of the program. Both sides use what stands below.
    type :: running_t
        type(background_t) :: background
        logical :: has_thread = .false.
        type(program_t) :: program
        type(queue_t) :: queue
        logical :: has_program = .true., has_screen = .true., is_writing = .false., is_told = .false.
        integer(int64) :: deadline = huge(0_int64)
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
            r%has_thread = .true.
            call background_start(r%background, attend, c_loc(p%running), ignored)
            r%has_thread = ignored%ok()
            if (.not. r%has_thread) nullify (r%wake)
        end associate
    end subroutine pty_start

    recursive subroutine attend(context)
        type(c_ptr), intent(in) :: context
        type(running_t), pointer :: r
        logical :: is_idle
        call c_f_pointer(context, r)
        do while (.not. r%has_ended)
            call step(r, .true., is_idle)
        end do
        if (associated(r%wake)) call r%wake()
    end subroutine attend

    subroutine look(r)
        !! Without a thread: everything that has happened by now.
        type(running_t), intent(inout) :: r
        logical :: is_idle
        if (r%has_thread) return
        is_idle = .false.
        do while (.not. (is_idle .or. r%has_ended .or. r%n >= LARGEST))
            call step(r, .false., is_idle)
        end do
    end subroutine look

    recursive subroutine step(r, waits, is_idle)
        !! One event of the program. `is_idle`: none has come and none was due.
        type(running_t), intent(inout) :: r
        logical, intent(in) :: waits
        logical, intent(out) :: is_idle
        type(event_t) :: event
        type(program_result_t) :: result
        type(status_t) :: status, ignored
        integer(int64) :: limit
        limit = 0
        if (waits) limit = max(0_int64, r%deadline - time_steady())
        call queue_wait(r%queue, event, status, limit)
        is_idle = .false.
        if (status%ok()) then
            select case (event%kind)
            case (EVENT_DATA)
                call keep(r, event%text)
            case (EVENT_ENDED)
                r%has_program = .false.
                ! what it wrote last. A child may keep the screen open
                r%deadline = time_steady() + SECOND / 4
            case (EVENT_CLOSED)
                if (event%tag == SCREEN) r%has_screen = .false.
                if (event%tag == KEYS_WRITTEN) r%is_writing = .false.
            case (EVENT_WRITTEN)
                r%is_writing = .false.
            case (EVENT_NONE)
                is_idle = time_steady() < r%deadline
                if (is_idle) return
                if (.not. r%has_program) r%has_screen = .false.
                if (r%has_program) call program_stop(r%program, ignored)
                r%deadline = huge(r%deadline)
            end select
            if (event%kind == EVENT_WOKEN .or. event%tag == KEYS_WRITTEN) call pass_keys(r)
            if (r%has_program .or. r%has_screen) return
        end if
        if (r%has_program) call program_stop(r%program, ignored)
        call program_result(r%program, result, status, wait=.true.)
        call lock_take(r%lock)
        r%exit_code = merge(result%exit_code, -1, status%ok())
        r%has_ended = .true.
        call lock_give(r%lock)
    end subroutine step

    recursive subroutine pass_keys(r)
        type(running_t), intent(inout) :: r
        type(status_t) :: status
        character(len=:), allocatable :: text
        logical :: is_closing
        call lock_take(r%lock)
        is_closing = r%is_closing
        text = ""
        if (.not. r%is_writing) then
            call move_alloc(r%keys, text)
            r%keys = ""
        end if
        call lock_give(r%lock)
        if (len(text) > 0) then
            call queue_write(r%queue, r%program%input, text, KEYS_WRITTEN, status)
            r%is_writing = status%ok()
        end if
        if (.not. is_closing .or. r%is_told) return
        r%is_told = .true.
        call program_stop(r%program, status, politely=.true.)
        if (r%has_program) r%deadline = time_steady() + 2 * SECOND
    end subroutine pass_keys

    subroutine keep(r, text)
        type(running_t), intent(inout) :: r
        character(*), intent(in) :: text
        character(len=:), allocatable :: grown
        logical :: wakes
        do
            call lock_take(r%lock)
            if (r%n < LARGEST .or. r%is_closing .or. .not. r%has_thread) exit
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
            call look(r)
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

    logical function pty_has_news(p) result(has_news)
        !! Whether pty_take has something to tell.
        type(pty_t), intent(inout) :: p
        has_news = .false.
        if (.not. associated(p%running)) return
        associate (r => p%running)
            call look(r)
            call lock_take(r%lock)
            has_news = r%n > 0 .or. r%has_ended
            call lock_give(r%lock)
        end associate
    end function pty_has_news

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
        call look(p%running)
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
        logical :: is_idle
        if (.not. associated(p%running)) return
        call lock_take(p%running%lock)
        p%running%is_closing = .true.
        call lock_give(p%running%lock)
        call queue_wake(p%running%queue, ignored)
        do while (.not. (p%running%has_thread .or. p%running%has_ended))
            call step(p%running, .true., is_idle)
        end do
        call background_wait(p%running%background)
        call queue_close(p%running%queue, ignored)
        call program_close(p%running%program, ignored)
        deallocate (p%running)
    end subroutine pty_end

end module fortui_pty
