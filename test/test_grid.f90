program test_grid
    !! The data grid by pointer and keyboard, headless, and where its text is
    !! painted: a row is selected by a press on any of its cells, the keys move
    !! the selection and the view with it, Tab passes the grid in one step, and
    !! numbers and their heading end at the same edge.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_paint, only: paint_list_t, paint_frame, face_weight, PAINT_TEXT, PAINT_RECT
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_node_rect, ui_focused_id
    use fortui_text, only: text_width
    use fortui_theme, only: theme, theme_select
    implicit none
    integer, parameter :: ROWS = 40
    character(len=12) :: cells(3, ROWS)
    type(grid_state_t) :: grid
    integer :: k, stat, changes = 0, failures = 0
    logical :: ok

    do k = 1, ROWS
        cells(:, k) = [character(12) :: "site " // ui_str(k), ui_str(k * k), "waiting"]
    end do
    call ui_init(headless_backend_t(), 600, 400, "grid", stat=stat)
    call frame()
    call pointer()
    call keys()
    call edges("fluent")
    call edges("classic")
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "grid: all checks passed"

contains

    subroutine pointer()
        real :: x, y, w, h
        ok = ui_node_rect("grid/rows/row#2", x, y, w, h)
        call press(x + w + 30.0, y + 0.5 * h)
        call check(grid%selected == 2, "a press on the second cell selects the row")
        call check(ui_focused_id() == "grid/rows/row#2", "and gives it the focus: " // ui_focused_id())
        call press(x + 580.0, y + 1.5 * h)
        call check(grid%selected == 3, "a press beside the last cell selects as well")
        call check(changes == 2, "each selection is reported once: " // ui_str(changes))
        call press(x + w + 30.0, 390.0)
        call check(grid%selected == 3, "a press below the grid selects no row that is scrolled out of sight")
    end subroutine pointer

    subroutine keys()
        real :: x, y, w, h
        call press_row(1)
        call key(KEY_ARROW_DOWN)
        call key(KEY_ARROW_DOWN)
        call check(grid%selected == 3, "Down moves the selection")
        call key(KEY_END)
        call check(grid%selected == ROWS, "End goes to the last row")
        call check(ui_focused_id() == "grid/rows/row#" // ui_str(ROWS), "with the focus")
        ok = ui_node_rect("grid/rows/row#" // ui_str(ROWS), x, y, w, h)
        call check(ok .and. y + h <= 330.0 .and. y >= 60.0, "and the view: row at " // ui_str(nint(y)))
        call key(KEY_TAB)
        call check(ui_focused_id() == "after", "Tab leaves the grid: " // ui_focused_id())
        call press_row(ROWS)
        call key(KEY_HOME)
        call check(grid%selected == 1, "Home goes to the first row")
        grid%sort_column = 2
        grid%descending = .true.
        call frame()
        call key(KEY_ARROW_UP)
        call check(grid%selected == 2, "Up follows the order shown")
        grid%sort_column = 0
        call key(KEY_HOME)
    end subroutine keys

    subroutine edges(name)
        character(*), intent(in) :: name
        type(fortui_context_t), pointer :: ctx
        type(paint_list_t) :: list
        integer :: i
        real :: head, number, last, text_start
        call theme_select(name, ok)
        call frame()
        call frame()
        ctx => get_default_context()
        call paint_frame(ctx%previous_frame, 1.0, 600.0, 400.0, list)
        head = 0; number = 0; last = 0; text_start = 0
        do i = 1, list%n
            if (list%cmds(i)%kind /= PAINT_TEXT) cycle
            select case (list%text_of(i))
            case ("Pages"); head = right_of(list, i)
            case ("4"); number = right_of(list, i)
            case ("25"); last = right_of(list, i)
            case ("State"); text_start = list%cmds(i)%x
            case ("waiting")
                call check(abs(list%cmds(i)%x - text_start) < 1.0, name // ": text starts under its heading")
            end select
        end do
        call check(number > 0.0 .and. abs(number - last) <= 1.0, name // ": numbers end at one edge")
        call check(abs(number - head) <= 1.0, name // ": under the end of their heading")
        call check(any([(list%cmds(i)%kind == PAINT_RECT .and. list%cmds(i)%w > 500.0 .and. list%cmds(i)%h < 40.0 &
            .and. list%cmds(i)%fill == merge(theme%selection, theme%chosen, name == "classic"), i=1, list%n)]), &
            name // ": the selected row is filled over its width")
    end subroutine edges

    real function right_of(list, i)
        type(paint_list_t), intent(in) :: list
        integer, intent(in) :: i
        right_of = list%cmds(i)%x + text_width(list%text_of(i), list%cmds(i)%size, face_weight(list%cmds(i)%face))
    end function right_of

    subroutine frame()
        call ui_frame_begin()
        call column_begin(4.0)
        if (data_grid("grid", [character(5) :: "Site", "Pages", "State"], cells, grid, 250.0)) changes = changes + 1
        if (button("after", "After")) continue
        call column_end()
        call ui_present()
    end subroutine frame

    subroutine press(x, y)
        real, intent(in) :: x, y
        call ui_inject_pointer(x, y, .true.)
        call frame()
        call ui_inject_pointer(x, y, .false.)
        call frame()
        call frame()
    end subroutine press

    subroutine press_row(i)
        integer, intent(in) :: i
        real :: x, y, w, h
        ok = ui_node_rect("grid/rows/row#" // ui_str(i), x, y, w, h)
        call press(x + 5.0, y + 0.5 * h)
    end subroutine press_row

    subroutine key(code)
        integer, intent(in) :: code
        call ui_inject_key(code)
        call frame()
        call frame()
    end subroutine key

    subroutine check(good, what)
        logical, intent(in) :: good
        character(*), intent(in) :: what
        if (good) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_grid
