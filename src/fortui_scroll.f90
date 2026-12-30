module fortui_scroll
    !! The scroll bar of lists, texts and scroll containers: where its thumb
    !! lies, for the painter, and how it scrolls, for the widgets.
    use fortui_context, only: widget_state_t
    use fortui_input, only: input_state_t, input_hovered
    use fortui_theme, only: theme
    implicit none
    private

    public :: scroll_thumb, scroll_by_bar, scroll_arrow_size

contains

    real function scroll_arrow_size()
        !! The height of the arrow buttons at both ends; 0 in looks without.
        scroll_arrow_size = 0.0
        if (theme%scroll_arrows) scroll_arrow_size = theme%scrollbar_width
    end function scroll_arrow_size

    pure subroutine scroll_thumb(track, viewport, total, offset, top, length)
        !! The thumb on a track of the height `track` for a view of `viewport`
        !! on `total`, scrolled down by `offset`.
        real, intent(in) :: track, viewport, total, offset
        real, intent(out) :: top, length
        real, parameter :: SHORTEST = 20.0
        length = min(track, max(SHORTEST, track * viewport / max(total, 1.0)))
        top = (track - length) * max(0.0, min(1.0, offset / max(total - viewport, 1.0)))
    end subroutine scroll_thumb

    subroutine scroll_by_bar(input, state, bar, viewport, total, line)
        !! The scroll bar at (x, y, w, h) `bar`: its thumb is dragged, a press
        !! beside the thumb goes on by a view, an arrow by a `line`. The caller
        !! keeps the offset within its limits and calls this only where the
        !! pointer reaches the bar.
        type(input_state_t), intent(in) :: input
        type(widget_state_t), intent(inout) :: state
        real, intent(in) :: bar(4), viewport, total, line
        real :: track, top, length, at, arrow
        arrow = scroll_arrow_size()
        track = bar(4) - 2.0 * arrow
        call scroll_thumb(track, viewport, total, state%scroll, top, length)
        if (input%pointer_pressed .and. total > viewport + 0.5 .and. &
            input_hovered(input, bar(1), bar(2), bar(3), bar(4))) then
            at = input%pointer_y - bar(2) - arrow
            if (at < 0.0) then
                state%scroll = state%scroll - line
            else if (at >= track) then
                state%scroll = state%scroll + line
            else if (at < top) then
                state%scroll = state%scroll - viewport
            else if (at >= top + length) then
                state%scroll = state%scroll + viewport
            else
                state%dragging = .true.
                state%anchor = state%scroll
            end if
        else if (.not. input%pointer_down) then
            state%dragging = .false.
        end if
        if (state%dragging) state%scroll = state%anchor + (input%pointer_y - input%press_y) * &
            (total - viewport) / max(track - length, 1.0)
    end subroutine scroll_by_bar

end module fortui_scroll
