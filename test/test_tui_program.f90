program test_tui_program
    !! A program with the terminal backend in a terminal of its own, whose screen
    !! the terminal emulator keeps: what it draws, keys, the mouse, a new size,
    !! a wake-up by another thread, and the main screen after its end.
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_system, only: program_own
    use fortstd_status, only: status_t
    use fortui
    use fortui_tui, only: tui_backend_t
    use fortui_process, only: process_t, process_start, process_poll
    use fortui_term, only: term_t, term_open, term_close, term_pump, term_write, term_resize, &
        term_available
    implicit none

    character(*), parameter :: ESC = achar(27)
#ifdef _WIN32
    character(*), parameter :: SLOW(3) = [character(24) :: "cmd.exe", "/c", "echo it"]
#else
    character(*), parameter :: SLOW(3) = [character(24) :: "sh", "-c", "sleep 0.1; echo it"]
#endif
    type(term_t), target, save :: t
    character(len=16) :: word
    integer :: failures = 0

    call get_command_argument(1, word)
    if (word == "app") then
        call application()
        stop
    end if
    if (.not. term_available()) stop
    call play()
    if (failures > 0) error stop "terminal backend tests failed"
    print *, "fortui terminal backend tests passed"

contains

    subroutine application()
        type(process_t) :: worker
        character(len=:), allocatable :: name, heard
        integer :: count, stat
        name = ""
        heard = "nothing"
        count = 0
        print "(a)", "before"
        call ui_init(tui_backend_t(), 80, 24, "test", stat=stat)
        if (stat /= 0) error stop 3
        do while (.not. ui_should_close())
            call ui_frame_begin()
            if (text_input("name", name, placeholder="Name", width=240.0)) continue
            if (button("press", "Press")) count = count + 1
            call text("name=" // name // "; count=" // ui_str(count) // ";")
            if (button("listen", "Listen")) call process_start(worker, SLOW)
            if (process_poll(worker)) heard = worker%output(1:2)
            call text("heard=" // heard // ";")
            if (button("quit", "Quit")) call ui_request_quit()
            call ui_present()
        end do
        call ui_shutdown()
        print "(a)", "after"
    end subroutine application

    subroutine play()
        type(status_t) :: status
        character(len=:), allocatable :: own
        character(len=512) :: command(2)
        logical :: ok
        integer :: row, col
        call program_own(own, status)
        command(1) = own
        command(2) = "app"
        call term_open(t, 24, 80, 8, 16, command, ok=ok)
        call check(ok, "the program starts")
        call expect("count=0;", "the window is drawn")
        call check(t%altscreen, "on the alternate screen")
        call term_write(t, achar(9) // "abc")
        call expect("name=abc;", "typed text reaches the field that the tab key chose")
        call find("Press", row, col)
        call click(row, col)
        call expect("count=1;", "a click presses the button")
        call find("Listen", row, col)
        call click(row, col)
        call expect("heard=it;", "the end of a process wakes the program")
        call term_resize(t, 30, 100, 8, 16)
        call wait_for_width()
        call find("Quit", row, col)
        call click(row, col)
        call expect("after", "the program ends")
        call check(.not. t%altscreen, "the main screen is back")
        call check(index(screen(), "before") > 0, "with what stood there")
        call check(t%exit_status == 0 .or. t%alive, "without an error")
        call term_close(t)
    end subroutine play

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        print "(2a)", "FAIL: ", what
        print "(a)", screen()
        failures = failures + 1
    end subroutine check

    subroutine click(row, col)
        !! As xterm reports it (SGR, counted from 1).
        integer, intent(in) :: row, col
        character(len=40) :: place
        write (place, "(i0,';',i0)") col + 1, row + 1
        call term_write(t, ESC // "[<0;" // trim(place) // "M" // ESC // "[<0;" // trim(place) // "m")
    end subroutine click

    subroutine find(text, row, col)
        character(*), intent(in) :: text
        integer, intent(out) :: row, col
        integer :: at
        at = index(screen(), text)
        call check(at > 0, "on the screen: " // text)
        row = (at - 1) / (t%cols + 1)
        col = modulo(at - 1, t%cols + 1)
    end subroutine find

    subroutine expect(text, what)
        character(*), intent(in) :: text, what
        integer(int64) :: start, now, rate
        call system_clock(start, rate)
        do
            if (term_pump(t)) continue
            if (index(screen(), text) > 0) return
            call system_clock(now)
            if (now - start > 5 * rate) exit
        end do
        call check(.false., what)
    end subroutine expect

    subroutine wait_for_width()
        !! The bottom line reaches the new edge once the program has drawn again.
        integer(int64) :: start, now, rate
        call system_clock(start, rate)
        do
            if (term_pump(t)) continue
            if (any(t%bg((t%rows - 1) * t%cols + 81:t%rows * t%cols) /= 0)) return
            call system_clock(now)
            if (now - start > 5 * rate) exit
        end do
        call check(.false., "the program fills the larger terminal")
    end subroutine wait_for_width

    function screen() result(text)
        character(len=(t%cols + 1) * t%rows) :: text
        integer :: r, c, code
        do r = 0, t%rows - 1
            do c = 1, t%cols
                code = t%cp(r * t%cols + c)
                if (code < 32 .or. code > 126) code = 35
                text(r * (t%cols + 1) + c:r * (t%cols + 1) + c) = achar(code)
            end do
            text((r + 1) * (t%cols + 1):(r + 1) * (t%cols + 1)) = new_line("a")
        end do
    end function screen

end program test_tui_program
