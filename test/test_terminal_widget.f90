program test_terminal_widget
    !! The terminal widget on the headless host: the grid follows the space the
    !! widget gets, typed text and Enter reach the program once the widget has
    !! the focus (Tab stays with it), and Ctrl+Shift+C copies the selection
    !! text the widget computes.
    use iso_fortran_env, only: int64
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_input, only: KEY_NONE
    use fortui_testing, only: ui_inject_press, ui_inject_text, ui_inject_key, ui_inject_pointer, ui_inject_drop, ui_focused_id
    use fortstd_system, only: time_sleep
    use fortui_term, only: term_t, term_close, term_available, term_has_output
    use fortui_terminal, only: terminal, terminal_keys, terminal_view_t, terminal_selection
    implicit none

    type(term_t), target, save :: t
    type(terminal_view_t), save :: v
    character(len=64) :: cmd(3)
    integer :: stat, k, failures
    integer(int64) :: t0, now, rate
    real :: cw, ch

    failures = 0
    if (.not. term_available()) then
        print *, "terminal widget tests skipped (no terminals on this system)"
        stop
    end if
    call ui_init(headless_backend_t(), 640, 400, "terminal", stat=stat)
    cmd(1) = "/bin/sh"
    cmd(2) = "-c"
    cmd(3) = "read -r x; echo got:$x; read -r k; echo k:$k; read -r y; echo $y; read -r z"
    call frame()
    call ui_cell_metrics(14.0, cw, ch)
    call check(v%cols == int(640.0 / v%cell_w) .and. v%rows == int(400.0 / v%cell_h), &
        "grid fills the widget")
    call check(t%cols == v%cols .and. t%rows == v%rows, "program sees the grid size")
    call check(trim(ui_focused_id()) == "term", "terminal has the focus")
    call ui_inject_key(KEY_TAB)
    call frame()
    call check(trim(ui_focused_id()) == "term", "Tab stays with the terminal")
    call ui_inject_text("hi")
    call frame()
    call ui_inject_key(KEY_ENTER)
    call system_clock(t0, rate)
    do k = 1, 1000
        call frame()
        if (index(row(1), "got:") > 0) exit
        call system_clock(now)
        if (real(now - t0) / real(rate) > 5.0) exit
    end do
    ! The Tab went to the program: the shell read it as part of the line.
    call check(index(row(1), "got:") == 1 .and. index(row(1), "hi") > 0, &
        "typed text reaches the program: " // row(1))
    call check_keys()
    v%selected = .true.
    v%anchor = [1, 0]
    v%head = [1, 3]
    call check(terminal_selection(t, v) == "got:", "selection text")
    call check_drag()
    call term_close(t)
    call ui_shutdown()
    if (failures > 0) error stop "terminal widget tests failed"
    print *, "fortui terminal widget tests passed"

contains

    subroutine check_keys()
        !! Keys reach the program without a composition, and only once.
        integer :: k, composed
        logical :: is_done
        type(ui_news_t) :: news
        ! This host looks for output by a timer, and the frame of the timer is
        ! composed. Right behind it comes one that only a key asks for.
        do k = 1, 1000
            call ui_frame_begin()
            news = ui_news("term")
            call compose()
            if (.not. news%is_small) exit
        end do
        call ui_inject_text("w")
        call ui_frame_begin()
        news = ui_news("term")
        is_done = terminal_keys("term", t, v)
        ! The echo can be there at once, and it does need a composition.
        call check(is_done .or. .not. news%is_small .or. term_has_output(t), &
            "a key goes on without a composition")
        if (is_done) then
            call check(ui_keep_frame(), "and the frame stays")
        else
            call compose()
        end if
        do k = 1, 300
            call time_sleep(10000000_int64)
            call frame()
            if (index(row(2), "w") > 0) exit
        end do
        call check(row(2) == "w", "the program shows it: " // row(2))
        call ui_inject_press(KEY_NONE, iachar("v"), MOD_CTRL + MOD_SHIFT)
        call ui_frame_begin()
        call check(.not. terminal_keys("term", t, v), "the terminal's own keys need one")
        call compose()
        call ui_inject_key(KEY_ENTER)
        composed = 0
        do k = 1, 300
            call ui_frame_begin()
            if (.not. terminal_keys("term", t, v)) then
                call compose()
                composed = composed + 1
            else if (.not. ui_keep_frame()) then
                call check(.false., "the frame stays for Enter")
            end if
            call time_sleep(10000000_int64)
            if (index(row(3), "k:") > 0) exit
        end do
        call check(row(3) == "k:w", "once: " // row(3))
    end subroutine check_keys

    subroutine check_drag()
        !! The selected text goes where the pointer lets it go, here into the
        !! same terminal, and the paths of files come as words of a shell.
        integer :: k
        call point(1, 5, .false.)
        call point(1, 1, .true.)
        call point(4, 9, .true.)
        call check(v%selected .and. all(v%head == [1, 3]), "a pull out of the selection leaves it as it is")
        call point(4, 9, .false.)
        call ui_inject_drop(1.0, 1.0, UI_DRAG_FILES, "/a" // achar(10) // "/it's b")
        call frame()
        call ui_inject_key(KEY_ENTER)
        do k = 1, 300
            call frame()
            call time_sleep(10000000_int64)
            if (index(row(5), "got:") > 0) exit
        end do
        call check(row(5) == "got:/a '/it'\''s b'", "a text and two files: " // row(5))
        v%selected = .true.
        v%anchor = [1, 0]
        v%head = [1, 3]
        call point(1, 1, .true.)
        call point(1, 1, .false.)
        call check(.not. v%selected, "a click takes the selection away")
    end subroutine check_drag

    subroutine point(line, col, down)
        integer, intent(in) :: line, col
        logical, intent(in) :: down
        call ui_inject_pointer((real(col) + 0.5) * v%cell_w, (real(line) + 0.5) * v%cell_h, down)
        call frame()
    end subroutine point

    subroutine frame()
        call ui_frame_begin()
        call compose()
    end subroutine frame

    subroutine compose()
        call terminal("term", t, v, 14.0, UI_FILL, UI_FILL, cmd)
        call ui_focus("term")
        call ui_present()
    end subroutine compose

    function row(r) result(s)
        integer, intent(in) :: r
        character(len=:), allocatable :: s
        integer :: c
        s = ""
        if (.not. allocated(t%cp)) return
        do c = 1, t%cols
            if (t%cp(r * t%cols + c) < 128) s = s // achar(t%cp(r * t%cols + c))
        end do
        s = trim(s)
    end function row

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            print *, "FAIL: ", what
            failures = failures + 1
        end if
    end subroutine check

end program test_terminal_widget
