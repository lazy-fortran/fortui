module fortui_grid
    !! The data grid: a table that sorts by its headings, filters and lets one
    !! row be selected, by the pointer anywhere in the row or by the keyboard.
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_core, only: ui_backend_capabilities
    use fortui_backend, only: ui_backend_caps_t
    use fortui_controls, only: icon, virtual_list_begin, virtual_list_end
    use fortui_frame, only: UI_CAPTION, UI_TONE_MUTED, UI_EMPHASIS_QUIET, label_size, &
        style_weight, ui_control_height, ui_control_padding
    use fortui_input, only: input_hovered, KEY_ARROW_UP, KEY_ARROW_DOWN, KEY_HOME, KEY_END, &
        KEY_PAGE_UP, KEY_PAGE_DOWN
    use fortui_layout, only: layout_fill_width, layout_get_cursor, layout_node_view, row_begin, &
        row_end, column_begin, column_end
    use fortui_theme, only: ROLE_LABEL
    use fortui_text, only: text_width, ui_str
    use fortui_widgets, only: button, text, text_input, scoped_id, composing, icon_size, ICON_GAP, &
        parse_number
    implicit none
    private

    public :: grid_state_t, data_grid

    type :: grid_state_t
        !! What a data grid keeps between frames: the sort column (0: the
        !! given order), its direction, the filter text, the selected row (an
        !! index of the given rows, 0: none) and the rows shown, in order.
        !! Set `dirty` when the cells changed and the grid has more than
        !! GRID_ALWAYS rows; smaller grids look at their cells every frame.
        integer :: sort_column = 0
        logical :: descending = .false.
        character(len=:), allocatable :: filter
        integer :: selected = 0
        integer, allocatable :: order(:)
        logical :: dirty = .true.
        integer :: seen_rows = -1, seen_columns = -1, seen_column = -1
        logical :: seen_descending = .false.
        character(len=:), allocatable :: seen_filter
    end type grid_state_t

    integer, parameter :: GRID_ALWAYS = 2000
    ! Rows looked at for the widths and the alignment of the columns.
    integer, parameter :: MEASURED = 200

contains

    logical function data_grid(id, columns, cells, state, height, widths, row_height) &
            result(changed)
        !! A table of `cells(column, row)` under `columns`: a click on a heading
        !! sorts by that column (again: the other way), the filter keeps rows
        !! that contain its text in any cell, a click on a row selects it. With
        !! the focus on a row, Up, Down, Page Up, Page Down, Home and End move
        !! the selection. Only the rows in view are composed. Numbers sort as
        !! numbers, and columns of numbers are aligned at the right. Returns
        !! whether the selection changed; `state%selected` is an index of the
        !! given rows.
        character(*), intent(in) :: id, columns(:), cells(:, :)
        type(grid_state_t), intent(inout) :: state
        real, intent(in) :: height
        real, intent(in), optional :: widths(:), row_height
        type(fortui_context_t), pointer :: ctx
        type(ui_backend_caps_t) :: caps
        real, allocatable :: w(:)
        logical, allocatable :: number(:)
        real :: rh
        integer :: nc, r, first, last, old, stop_row
        changed = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        nc = size(columns)
        old = state%selected
        if (.not. allocated(state%filter)) state%filter = ''
        rh = ui_control_height()
        if (present(row_height)) rh = row_height
        number = [(number_column(cells(r, :)), r=1, nc)]
        if (present(widths)) then
            w = widths(1:nc)
        else
            w = [(natural_width(columns(r), cells(r, :)), r=1, nc)]
        end if
        call column_begin(4.0, id=id, look="fui-grid")
        call row_begin(8.0, height=ui_control_height())
        call icon('edit-find', tone=UI_TONE_MUTED)
        if (text_input("filter", state%filter, placeholder="Filter", &
            width=min(280.0, layout_fill_width()), label="Filter")) state%dirty = .true.
        call grid_order(state, cells)
        call text(ui_str(size(state%order)) // " / " // ui_str(size(cells, 2)), style=UI_CAPTION, &
            tone=UI_TONE_MUTED)
        call row_end()
        call heading(columns, number, w, state)
        call grid_order(state, cells)
        ! A browser moves its own focus from row to row.
        caps = ui_backend_capabilities()
        if (.not. caps%host_driven) call row_keys(ctx, state, rh, height)
        call virtual_list_begin("rows", size(state%order), rh, height, first, last)
        stop_row = 0
        do r = first, last
            if (stop_row == 0 .or. state%order(r) == state%selected) stop_row = state%order(r)
        end do
        do r = first, last
            call grid_row(ctx, cells(:, state%order(r)), state%order(r), number, w, rh, state, &
                caps%host_driven, state%order(r) == stop_row)
        end do
        call virtual_list_end()
        call column_end()
        changed = state%selected /= old
    end function data_grid

    subroutine heading(columns, number, w, state)
        character(*), intent(in) :: columns(:)
        logical, intent(in) :: number(:)
        real, intent(in) :: w(:)
        type(grid_state_t), intent(inout) :: state
        character(len=:), allocatable :: look, arrow
        integer :: j
        call row_begin(0.0, look="fui-grid-head")
        do j = 1, size(columns)
            look = "fui-grid-head"
            if (number(j)) look = "fui-grid-head-number"
            if (state%sort_column /= j) then
                if (button("head", trim(columns(j)), key=j, emphasis=UI_EMPHASIS_QUIET, width=w(j), &
                    look=look)) then
                    state%sort_column = j
                    state%descending = .false.
                end if
            else
                arrow = "go-up"
                if (state%descending) arrow = "go-down"
                if (button("head", trim(columns(j)), key=j, emphasis=UI_EMPHASIS_QUIET, width=w(j), &
                    look=look, icon=arrow)) state%descending = .not. state%descending
            end if
        end do
        call row_end()
    end subroutine heading

    subroutine grid_row(ctx, cells, i, number, w, rh, state, host_driven, tab_stop)
        !! Row `i` of the cells given. A press anywhere in it selects it. Tab
        !! stops at one row of the grid only, `tab_stop`.
        type(fortui_context_t), intent(inout) :: ctx
        character(*), intent(in) :: cells(:)
        integer, intent(in) :: i
        logical, intent(in) :: number(:), host_driven, tab_stop
        real, intent(in) :: w(:), rh
        type(grid_state_t), intent(inout) :: state
        character(len=:), allocatable :: look
        logical :: over
        integer :: j
        over = .false.
        if (.not. host_driven) over = row_pointed(ctx, rh)
        if (over .and. ctx%input%pointer_pressed) then
            state%selected = i
            ctx%focus_request = scoped_id("row", i)
            ctx%focus_name = ""
            ctx%followup = .true.
        end if
        look = "fui-grid-row"
        if (over) look = "fui-grid-row-hovered"
        if (i == state%selected) look = "fui-grid-row-selected"
        call row_begin(0.0, height=rh, look=look)
        if (button("row", trim(cells(1)), key=i, emphasis=UI_EMPHASIS_QUIET, width=w(1), &
            height=rh, pressed=i == state%selected, ellipsis=.true., look=cell_look(number(1)))) &
            state%selected = i
        associate (f => ctx%current_frame)
            if (.not. host_driven) f%nodes(f%count)%focusable = tab_stop .or. i == state%selected
        end associate
        do j = 2, size(cells)
            call text(trim(cells(j)), width=w(j), ellipsis=.true., look=cell_look(number(j)))
        end do
        call row_end()
    end subroutine grid_row

    logical function row_pointed(ctx, rh)
        !! The pointer is over the row about to be composed, where it shows.
        type(fortui_context_t), intent(in) :: ctx
        real, intent(in) :: rh
        real :: x, y, clip(4)
        integer :: layer
        call layout_get_cursor(x, y)
        call layout_node_view(clip, layer)
        row_pointed = layer >= ctx%input%hover_layer .and. &
            input_hovered(ctx%input, clip(1), clip(2), clip(3), clip(4)) .and. &
            input_hovered(ctx%input, x, y, layout_fill_width(), rh)
    end function row_pointed

    subroutine row_keys(ctx, state, rh, height)
        !! The keys that move the selection while a row has the focus, which
        !! goes with it. The list scrolls by the least that shows the row.
        type(fortui_context_t), intent(inout) :: ctx
        type(grid_state_t), intent(inout) :: state
        real, intent(in) :: rh, height
        character(len=:), allocatable :: focus, rows
        integer :: at, k, n, page, st
        rows = scoped_id("rows/row") // "#"
        focus = trim(ctx%input%focus_id)
        if (index(focus, rows) /= 1) return
        n = size(state%order)
        at = findloc(state%order, nint(parse_number(focus(len(rows) + 1:), 0.0)), dim=1)
        if (at == 0) return
        page = max(1, int(height / rh) - 1)
        do k = 1, ctx%input%key_count
            select case (ctx%input%keys(k))
            case (KEY_ARROW_UP); at = max(1, at - 1)
            case (KEY_ARROW_DOWN); at = min(n, at + 1)
            case (KEY_PAGE_UP); at = max(1, at - page)
            case (KEY_PAGE_DOWN); at = min(n, at + page)
            case (KEY_HOME); at = 1
            case (KEY_END); at = n
            case default; cycle
            end select
            state%selected = state%order(at)
            ctx%focus_request = rows // ui_str(state%selected)
            ctx%focus_name = ""
            ctx%followup = .true.
            st = ctx%state(scoped_id("rows"))
            ctx%states(st)%scroll = max(real(at) * rh - height, min(ctx%states(st)%scroll, &
                real(at - 1) * rh))
        end do
    end subroutine row_keys

    pure function cell_look(number) result(look)
        logical, intent(in) :: number
        character(len=:), allocatable :: look
        look = "fui-grid-cell"
        if (number) look = "fui-grid-number"
    end function cell_look

    logical function number_column(cells)
        !! Every cell that says something, of the first rows, is a number.
        character(*), intent(in) :: cells(:)
        integer :: r
        number_column = .false.
        do r = 1, min(size(cells), MEASURED)
            if (len_trim(cells(r)) == 0) cycle
            number_column = parse_number(trim(adjustl(cells(r))), huge(1.0)) /= huge(1.0)
            if (.not. number_column) return
        end do
    end function number_column

    real function natural_width(column, cells) result(w)
        !! Room for the heading with its arrow and for the first rows' cells.
        character(*), intent(in) :: column, cells(:)
        real :: size_l
        integer :: r
        size_l = label_size()
        w = text_width(trim(column), size_l, style_weight(ROLE_LABEL)) + icon_size(size_l) + ICON_GAP
        do r = 1, min(size(cells), MEASURED)
            w = max(w, text_width(trim(cells(r)), size_l))
        end do
        w = min(real(ceiling(w)) + 2.0 * ui_control_padding(), 240.0)
    end function natural_width

    subroutine grid_order(state, cells)
        !! The rows shown: those matching the filter, stably sorted.
        type(grid_state_t), intent(inout) :: state
        character(*), intent(in) :: cells(:, :)
        integer :: nr, nc, r, n
        integer, allocatable :: keep(:)
        character(len=:), allocatable :: needle
        nc = size(cells, 1)
        nr = size(cells, 2)
        if (.not. state%dirty .and. nr > GRID_ALWAYS .and. allocated(state%order) .and. &
            allocated(state%seen_filter)) then
            if (state%seen_rows == nr .and. state%seen_columns == nc .and. &
                state%seen_column == state%sort_column .and. &
                (state%seen_descending .eqv. state%descending) .and. &
                state%seen_filter == state%filter) return
        end if
        needle = lower(trim(state%filter))
        allocate (keep(nr))
        n = 0
        do r = 1, nr
            if (len(needle) > 0) then
                if (.not. any_cell(r)) cycle
            end if
            n = n + 1
            keep(n) = r
        end do
        state%order = keep(1:n)
        if (state%sort_column >= 1 .and. state%sort_column <= nc .and. n > 1) &
            call merge_sort(state%order, cells(state%sort_column, :), state%descending)
        if (state%selected > nr) state%selected = 0
        state%dirty = .false.
        state%seen_rows = nr
        state%seen_columns = nc
        state%seen_column = state%sort_column
        state%seen_descending = state%descending
        state%seen_filter = state%filter

    contains

        logical function any_cell(row)
            integer, intent(in) :: row
            integer :: j
            any_cell = .false.
            do j = 1, nc
                if (index(lower(trim(cells(j, row))), needle) > 0) then
                    any_cell = .true.
                    return
                end if
            end do
        end function any_cell

    end subroutine grid_order

    subroutine merge_sort(order, keys, descending)
        !! Stable sort of `order` by keys(order(:)).
        integer, intent(inout) :: order(:)
        character(*), intent(in) :: keys(:)
        logical, intent(in) :: descending
        integer, allocatable :: tmp(:)
        real, allocatable :: num(:)
        logical, allocatable :: isnum(:)
        integer :: width, lo, mid, hi, i, j, k, n
        n = size(order)
        allocate (tmp(n), num(size(keys)), isnum(size(keys)))
        do i = 1, size(keys)
            num(i) = parse_number(trim(adjustl(keys(i))), huge(1.0))
            isnum(i) = num(i) /= huge(1.0)
        end do
        width = 1
        do while (width < n)
            lo = 1
            do while (lo <= n)
                mid = min(lo + width, n + 1)
                hi = min(lo + 2 * width, n + 1)
                i = lo
                j = mid
                k = lo
                do while (i < mid .and. j < hi)
                    if (before(order(j), order(i))) then
                        tmp(k) = order(j)
                        j = j + 1
                    else
                        tmp(k) = order(i)
                        i = i + 1
                    end if
                    k = k + 1
                end do
                do while (i < mid)
                    tmp(k) = order(i)
                    i = i + 1
                    k = k + 1
                end do
                do while (j < hi)
                    tmp(k) = order(j)
                    j = j + 1
                    k = k + 1
                end do
                lo = hi
            end do
            order = tmp
            width = 2 * width
        end do

    contains

        logical function before(a, b)
            !! Strictly before: equal keys keep their order.
            integer, intent(in) :: a, b
            if (isnum(a) .and. isnum(b)) then
                before = num(a) < num(b)
                if (descending) before = num(a) > num(b)
            else if (isnum(a) .neqv. isnum(b)) then
                ! Numbers before text, either way.
                before = isnum(a)
            else
                before = llt(lower(trim(keys(a))), lower(trim(keys(b))))
                if (descending) before = lgt(lower(trim(keys(a))), lower(trim(keys(b))))
            end if
        end function before

    end subroutine merge_sort

    pure function lower(s) result(t)
        character(*), intent(in) :: s
        character(len=len(s)) :: t
        integer :: i, c
        t = s
        do i = 1, len(s)
            c = iachar(s(i:i))
            if (c >= 65 .and. c <= 90) t(i:i) = achar(c + 32)
        end do
    end function lower

end module fortui_grid
