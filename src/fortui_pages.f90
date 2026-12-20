module fortui_pages
    !! A view of pages, as documents and print previews show them: pages
    !! stacked with gaps on a canvas, scrolled with the wheel or keys, zoomed
    !! with Ctrl+wheel around the pointer or to the window's width, and only
    !! the pages in view built. Page contents are the application's, drawn
    !! with canvas_run, canvas_rect and canvas_image at the page's origin in
    !! world units (points for documents):
    !!
    !!     call page_view_begin("doc", pv, widths, heights)
    !!     do k = pv%first, pv%last
    !!         call page_view_origin(pv, k, x0, y0)
    !!         call canvas_run(x0 + 72.0, y0 + 90.0, "Text", 11.0, "Carlito")
    !!     end do
    !!     call page_view_end(pv)
    use iso_fortran_env, only: int32
    use fortui_frame, only: canvas_view_t, UI_CURSOR_TEXT
    use fortui_core, only: ui_set_cursor
    use fortui_canvas, only: canvas_events_t
    use fortui_widgets, only: canvas_begin, canvas_end, canvas_rect
    use fortui_input, only: MOD_CTRL, MOD_META, MOD_PRIMARY
    use fortui_theme, only: theme, theme_rgb, STYLE_CLASSIC
    implicit none
    private

    type, public :: page_view_t
        real :: zoom = 1.0           ! logical pixels per world unit
        real :: scroll = -1.0e30     ! world y at the top of the view (start: above page 1)
        real :: scroll_x = 0.0       ! world x at the left of the view when wider than view
        logical :: fit_width = .true.
        real :: gap = 12.0           ! logical pixels between pages
        ! Pages built this frame, the page at the middle of the view, its count.
        integer :: first = 1, last = 0, page = 1, count = 0
        ! A click this frame: its page (0 for none) and position on it in world units.
        logical :: clicked = .false.
        integer :: click_page = 0
        real :: click_x = 0.0, click_y = 0.0
        ! The pointer over the view: the nearest page and the position on it in
        ! world units, clamped to that page, for selecting text by dragging.
        ! The press, drag and release of this frame are in `events`.
        integer :: pointer_page = 0
        real :: pointer_x = 0.0, pointer_y = 0.0
        ! True when the pointer lies inside a page's rectangle (not the workspace).
        logical :: pointer_on_page = .false.
        ! The view's size in logical pixels, from the last frame.
        real :: width = 800.0, height = 600.0
        real, allocatable :: top(:), w(:), h(:)
        type(canvas_view_t) :: view
        type(canvas_events_t) :: events
    end type page_view_t

    public :: page_view_begin, page_view_end, page_view_origin, page_view_go, page_view_zoom

contains

    subroutine page_view_begin(id, pv, widths, heights, width, height, keyboard)
        !! The canvas of the view; pages `widths(k)` by `heights(k)` world units.
        !! With `keyboard` it takes the keys while focused (canvas_keys), for
        !! typing into the pages; chords with Ctrl or Meta stay the
        !! application's shortcuts.
        character(*), intent(in) :: id
        type(page_view_t), intent(inout) :: pv
        real, intent(in) :: widths(:), heights(:)
        real, intent(in), optional :: width, height
        logical, intent(in), optional :: keyboard
        real :: total, wx, wy
        integer :: k
        pv%count = size(widths)
        if (allocated(pv%top)) deallocate (pv%top, pv%w, pv%h)
        allocate (pv%top(pv%count), pv%w(pv%count), pv%h(pv%count))
        pv%w = widths
        pv%h = heights
        if (pv%fit_width .and. pv%count > 0) &
            pv%zoom = max(0.05, (pv%width - 2.0 * pv%gap) / maxval(widths))
        call stack(pv, total)
        call place(pv, total)
        call canvas_begin(id, pv%view, pv%events, width, height, fill=workspace(), keyboard=keyboard, &
            shortcuts=.true.)
        if (pv%events%width /= pv%width .or. pv%events%height /= pv%height) then
            pv%width = pv%events%width
            pv%height = pv%events%height
            if (pv%fit_width .and. pv%count > 0) &
                pv%zoom = max(0.05, (pv%width - 2.0 * pv%gap) / maxval(widths))
            call stack(pv, total)
            call place(pv, total)
        end if
        pv%clicked = .false.
        pv%click_page = 0
        if (pv%events%pinch /= 1.0) then
            call zoom_at(pv, total, pv%events%pinch, pv%events%gesture_x, pv%events%gesture_y)
        end if
        if (pv%events%hovered .and. (pv%events%wheel /= 0.0 .or. pv%events%wheel_x /= 0.0)) then
            if (pv%events%wheel /= 0.0 .and. &
                iand(pv%events%mods, MOD_CTRL + MOD_META + MOD_PRIMARY) /= 0) then
                call zoom_at(pv, total, 1.1**pv%events%wheel, pv%events%local_x, pv%events%local_y)
            else
                pv%scroll = pv%scroll - 48.0 * pv%events%wheel / pv%zoom
                pv%scroll_x = pv%scroll_x - 48.0 * pv%events%wheel_x / pv%zoom
                call place(pv, total)
            end if
        end if
        if (pv%events%clicked) then
            wx = (pv%events%local_x - pv%view%pan_x) / pv%view%zoom
            wy = (pv%events%local_y - pv%view%pan_y) / pv%view%zoom
            do k = 1, pv%count
                if (wy >= pv%top(k) .and. wy <= pv%top(k) + pv%h(k) .and. wx >= 0.0 .and. &
                    wx <= pv%w(k)) then
                    pv%clicked = .true.
                    pv%click_page = k
                    pv%click_x = wx
                    pv%click_y = wy - pv%top(k)
                end if
            end do
        end if
        pv%pointer_page = 0
        pv%pointer_on_page = .false.
        if (pv%events%hovered .or. pv%events%captured) then
            wx = (pv%events%local_x - pv%view%pan_x) / pv%view%zoom
            wy = (pv%events%local_y - pv%view%pan_y) / pv%view%zoom
            do k = 1, pv%count
                ! the page the pointer is on, or the last one whose top is above it
                if (k > 1 .and. wy < pv%top(k)) exit
                pv%pointer_page = k
            end do
            if (pv%pointer_page > 0) then
                k = pv%pointer_page
                pv%pointer_x = min(max(wx, 0.0), pv%w(k))
                pv%pointer_y = min(max(wy - pv%top(k), 0.0), pv%h(k))
                pv%pointer_on_page = pv%events%hovered .and. wx >= 0.0 .and. wx <= pv%w(k) .and. &
                    wy >= pv%top(k) .and. wy <= pv%top(k) + pv%h(k)
            end if
        end if
        if (present(keyboard)) then
            if (keyboard .and. (pv%pointer_on_page .or. pv%events%captured)) &
                call ui_set_cursor(UI_CURSOR_TEXT)
        end if
        pv%first = pv%count + 1
        pv%last = 0
        do k = 1, pv%count
            if (pv%top(k) + pv%h(k) < pv%scroll) cycle
            if (pv%top(k) > pv%scroll + pv%height / pv%zoom) cycle
            pv%first = min(pv%first, k)
            pv%last = max(pv%last, k)
        end do
        pv%page = 1
        do k = 1, pv%count
            if (pv%top(k) <= pv%scroll + 0.5 * pv%height / pv%zoom) pv%page = k
        end do
        do k = pv%first, pv%last
            call canvas_rect(pv%w(k), pv%top(k) + 2.0 / pv%zoom, 2.0 / pv%zoom, pv%h(k), shadow())
            if (pv%w(k) > 2.0 / pv%zoom) call canvas_rect(2.0 / pv%zoom, pv%top(k) + pv%h(k), &
                pv%w(k) - 2.0 / pv%zoom, 2.0 / pv%zoom, shadow())
            call canvas_rect(0.0, pv%top(k), pv%w(k), pv%h(k), int(z'FFFFFFFF', int32))
        end do
    end subroutine page_view_begin

    subroutine stack(pv, total)
        !! Page tops in world units, a gap of `gap` logical pixels apart.
        type(page_view_t), intent(inout) :: pv
        real, intent(out) :: total
        integer :: k
        total = 0.0
        do k = 1, pv%count
            pv%top(k) = total
            total = total + pv%h(k) + pv%gap / pv%zoom
        end do
    end subroutine stack

    subroutine zoom_at(pv, total, factor, local_x, local_y)
        !! Zoom around (local_x, local_y), keeping the world point under the pointer.
        type(page_view_t), intent(inout) :: pv
        real, intent(inout) :: total
        real, intent(in) :: factor, local_x, local_y
        real :: wx, wy, before
        wx = (local_x - pv%view%pan_x) / pv%zoom
        wy = pv%scroll + local_y / pv%zoom
        before = pv%zoom
        pv%zoom = min(8.0, max(0.1, pv%zoom * factor))
        pv%fit_width = .false.
        if (before /= pv%zoom) then
            call stack(pv, total)
            pv%scroll_x = wx - local_x / pv%zoom
            pv%scroll = wy - local_y / pv%zoom
            call place(pv, total)
        end if
    end subroutine zoom_at

    subroutine place(pv, total)
        !! Scroll kept inside the pages, centred horizontally when they fit.
        type(page_view_t), intent(inout) :: pv
        real, intent(in) :: total
        real :: widest
        widest = 0.0
        if (pv%count > 0) widest = maxval(pv%w)
        pv%scroll = max(-pv%gap / pv%zoom, min(pv%scroll, total - pv%height / pv%zoom + &
            pv%gap / pv%zoom))
        if (total * pv%zoom < pv%height) pv%scroll = -pv%gap / pv%zoom
        pv%view%zoom = pv%zoom
        if (widest * pv%zoom + 2.0 * pv%gap <= pv%width) then
            pv%view%pan_x = 0.5 * (pv%width - widest * pv%zoom)
            pv%scroll_x = -pv%view%pan_x / pv%zoom
        else
            pv%scroll_x = max(-pv%gap / pv%zoom, min(pv%scroll_x, widest - pv%width / pv%zoom + &
                pv%gap / pv%zoom))
            pv%view%pan_x = -pv%scroll_x * pv%zoom
        end if
        pv%view%pan_y = -pv%scroll * pv%zoom
    end subroutine place

    subroutine page_view_end(pv)
        type(page_view_t), intent(inout) :: pv
        call canvas_end(pv%view)
    end subroutine page_view_end

    subroutine page_view_origin(pv, k, x, y)
        !! World coordinates of the top left corner of page k.
        type(page_view_t), intent(in) :: pv
        integer, intent(in) :: k
        real, intent(out) :: x, y
        x = 0.0
        y = pv%top(k)
    end subroutine page_view_origin

    subroutine page_view_go(pv, k)
        !! Scroll so that page k starts at the top of the view.
        type(page_view_t), intent(inout) :: pv
        integer, intent(in) :: k
        if (.not. allocated(pv%top)) return
        if (k < 1 .or. k > size(pv%top)) return
        pv%scroll = pv%top(k) - pv%gap / pv%zoom
    end subroutine page_view_go

    subroutine page_view_zoom(pv, zoom)
        !! A fixed zoom (logical pixels per world unit), or fit to width when 0.
        type(page_view_t), intent(inout) :: pv
        real, intent(in) :: zoom
        pv%fit_width = zoom <= 0.0
        if (zoom > 0.0) pv%zoom = zoom
    end subroutine page_view_zoom

    integer(int32) function workspace() result(c)
        !! The colour around pages: Windows 95's application workspace in
        !! classic, the Fluent neutral background otherwise.
        if (theme%kind == STYLE_CLASSIC) then
            c = theme_rgb(int(z'808080'))
        else if (theme%dark) then
            c = theme_rgb(int(z'1B1B1B'))
        else
            c = theme_rgb(int(z'E6E6E6'))
        end if
    end function workspace

    integer(int32) function shadow() result(c)
        if (theme%kind == STYLE_CLASSIC) then
            c = theme_rgb(int(z'000000'))
        else
            c = theme_rgb(int(z'000000'), 64)
        end if
    end function shadow

end module fortui_pages
