program test_scroll_bar
    !! The scroll bar of a scroll container by the pointer, the room its content
    !! leaves to it, a list that needs none, and a dialog as high as what it holds.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_testing, only: ui_inject_pointer, ui_node_rect
    implicit none
    character(len=4) :: names(3) = [character(4) :: "one", "two", "last"]
    integer :: stat, row = 1, held = 1, failures = 0, k
    logical :: ok
    real :: x, y, w, h, before

    call ui_init(headless_backend_t(), 600, 700, "scroll bar", stat=stat)
    do k = 1, 3
        call frame()
    end do
    ok = ui_node_rect("rows/line#1", x, y, w, h)
    call check(abs(x + w - 590.0) < 0.5, "the content leaves 10 to the bar: " // ui_str(nint(x + w)))
    call check(abs(y) < 0.5, "it starts at the top")
    ! 40 lines of 32 in a view of 200: the thumb is 31.25 high and has 168.75 to go.
    call hold(595.0, 10.0)
    call hold(595.0, 10.0 + 168.75 / 2.0)
    ok = ui_node_rect("rows/line#1", x, y, w, h)
    call check(abs(y + 540.0) < 2.0, "the thumb dragged half its way shows the middle: " // ui_str(nint(y)))
    call let_go(595.0, 10.0 + 168.75 / 2.0)
    call click(595.0, 195.0)
    ok = ui_node_rect("rows/line#1", x, before, w, h)
    call check(abs(before - y + 200.0) < 0.5, "a press below the thumb goes on by a view")
    call click(585.0, 210.0 + 8.0 + 2.5 * 25.0)
    call check(row == 3, "a list that shows all has no bar: row " // ui_str(row))

    do k = 1, 4
        call frame(dialog=.true.)
    end do
    ok = ui_node_rect("ask/answer#1", x, y, w, h)
    call check(ok .and. abs(700.0 - (y + h) - top_of_dialog()) < 1.0, "the dialog ends below its content: " // &
        ui_str(nint(top_of_dialog())) // " above, " // ui_str(nint(700.0 - y - h)) // " below")
    before = top_of_dialog()
    held = 3
    do k = 1, 4
        call frame(dialog=.true.)
    end do
    call check(top_of_dialog() < before - 30.0, "and grows with it")
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "scroll bar: all checks passed"

contains

    real function top_of_dialog()
        !! Where the first line of the dialog starts.
        logical :: found
        real :: a, b, c
        found = ui_node_rect("ask/first", a, top_of_dialog, b, c)
        if (.not. found) error stop "no dialog"
        ! Above it are the heading and a gap of 12.
        top_of_dialog = top_of_dialog - 12.0 - 21.25
    end function top_of_dialog

    subroutine frame(dialog)
        logical, intent(in), optional :: dialog
        integer :: i
        call ui_frame_begin()
        call column_begin(10.0)
        call scroll_begin("rows", 200.0)
        do i = 1, 40
            if (button("line", "Line " // ui_str(i), key=i, width=UI_FILL)) continue
        end do
        call scroll_end()
        if (list_box("list", names, row, height=100.0)) continue
        call column_end()
        if (present(dialog)) then
            call modal_begin("ask", "Title", width=300.0)
            if (button("first", "First")) continue
            do i = held, 1, -1
                if (button("answer", "Answer", key=i)) continue
            end do
            call modal_end()
        end if
        call ui_present()
    end subroutine frame

    subroutine hold(px, py)
        real, intent(in) :: px, py
        call ui_inject_pointer(px, py, .true.)
        call frame()
        call frame()
    end subroutine hold

    subroutine let_go(px, py)
        real, intent(in) :: px, py
        call ui_inject_pointer(px, py, .false.)
        call frame()
        call frame()
    end subroutine let_go

    subroutine click(px, py)
        real, intent(in) :: px, py
        call hold(px, py)
        call let_go(px, py)
    end subroutine click

    subroutine check(good, what)
        logical, intent(in) :: good
        character(*), intent(in) :: what
        if (good) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_scroll_bar
