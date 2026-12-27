module fortui_tty
    !! The terminal device of the TUI backend. One queue takes its input, the
    !! changes of its size and the calls of other threads.
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_program, only: queue_t, event_t, queue_open, queue_read, queue_remove, &
        queue_wait, queue_wake, EVENT_DATA, EVENT_CLOSED, EVENT_WOKEN, EVENT_RESIZED
    use fortstd_status, only: status_t, STD_ERR_BUSY
    use fortstd_system, only: time_steady
    use fortstd_terminal, only: terminal_t, terminal_size_t, terminal_open, terminal_close, &
        terminal_size, terminal_write, terminal_read
    implicit none
    private

    public :: tty_open, tty_close, tty_read, tty_write, tty_size, tty_query, tty_wake

    integer, parameter, public :: TTY_NOTHING = 0, TTY_DATA = 1, TTY_RESIZED = 2, &
        TTY_WOKEN = 3, TTY_LOST = 4

    integer, parameter :: KEYS = 1
    integer(int64), parameter :: MILLISECOND = 1000000_int64

    type(terminal_t), save :: terminal
    ! Opened once and never closed: other threads may call tty_wake at any time.
    type(queue_t), save :: queue
    logical, save :: has_queue = .false., is_lost = .false.

contains

    logical function tty_open() result(ok)
        !! Raw mode; false if there is no terminal.
        type(status_t) :: status, ignored
        ok = .false.
        if (.not. has_queue) then
            call queue_open(queue, status)
            if (.not. status%ok()) return
            has_queue = .true.
        end if
        call terminal_open(terminal, status)
        if (.not. status%ok()) return
        call queue_read(queue, terminal, KEYS, status)
        ok = status%ok()
        is_lost = .not. ok
        if (.not. ok) call terminal_close(terminal, ignored)
    end function tty_open

    logical function tty_close() result(ok)
        !! The mode from before tty_open.
        type(status_t) :: status
        call queue_remove(queue, KEYS)
        call terminal_close(terminal, status)
        ok = status%ok()
    end function tty_close

    integer function tty_read(text, timeout_ms) result(what)
        !! Waits up to timeout_ms (negative: without limit) for input bytes,
        !! a new size or tty_wake.
        character(len=:), allocatable, intent(out) :: text
        integer, intent(in) :: timeout_ms
        type(event_t) :: event
        type(status_t) :: status
        text = ""
        what = TTY_LOST
        if (is_lost) return
        if (timeout_ms < 0) then
            call queue_wait(queue, event, status)
        else
            call queue_wait(queue, event, status, limit=timeout_ms * MILLISECOND)
        end if
        if (.not. status%ok()) return
        select case (event%kind)
        case (EVENT_DATA)
            what = TTY_DATA
            call move_alloc(event%text, text)
        case (EVENT_RESIZED)
            what = TTY_RESIZED
        case (EVENT_WOKEN)
            what = TTY_WOKEN
        case (EVENT_CLOSED)
            is_lost = .true.
        case default
            what = TTY_NOTHING
        end select
    end function tty_read

    logical function tty_write(text) result(ok)
        character(*), intent(in) :: text
        type(status_t) :: status
        call terminal_write(terminal, text, status)
        ok = status%ok()
    end function tty_write

    logical function tty_size(size) result(ok)
        !! In cells and pixels (0 when unknown).
        type(terminal_size_t), intent(out) :: size
        type(status_t) :: status
        call terminal_size(terminal, size, status)
        ok = status%ok()
    end function tty_size

    function tty_query(query, timeout_ms) result(reply)
        !! Sends `query`, which ends with ESC [ c, and collects the replies until
        !! the one to that (primary device attributes) or the time is up. This
        !! works over ssh, where environment variables do not cross.
        character(*), intent(in) :: query
        integer, intent(in) :: timeout_ms
        character(len=:), allocatable :: reply, part
        type(status_t) :: status
        integer(int64) :: deadline
        logical :: resized
        reply = ""
        if (.not. tty_write(query)) return
        deadline = time_steady() + timeout_ms * MILLISECOND
        do while (.not. has_attributes(reply))
            call terminal_read(terminal, part, resized, status, limit=deadline - time_steady())
            if (.not. status%ok()) return
            reply = reply // part
        end do
    end function tty_query

    pure logical function has_attributes(text) result(found)
        !! ESC [ ? digits and semicolons c.
        character(*), intent(in) :: text
        integer :: at, step
        at = 1
        found = .false.
        do
            step = index(text(at:), achar(27) // "[?")
            if (step == 0) return
            at = at + step + 2
            step = verify(text(at:), "0123456789;")
            if (step == 0) return
            found = text(at + step - 1:at + step - 1) == "c"
            if (found) return
        end do
    end function has_attributes

    subroutine tty_wake() bind(C, name="fortui_tty_wake")
        !! Any thread ends the wait of tty_read.
        type(status_t) :: status
        if (has_queue) call queue_wake(queue, status)
    end subroutine tty_wake

end module fortui_tty
