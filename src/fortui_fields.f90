module fortui_fields
    !! Controls of dialogs and side panels: a number field with step buttons
    !! (font sizes, spacing, margins) and a tree of items that open and close
    !! (document outlines, folders).
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_frame, only: ui_node_t, UI_MENU_ITEM, label_size, ui_control_height
    use fortui_layout, only: row_begin, row_end, column_begin, column_end, layout_fill_width
    use fortui_widgets, only: button, text_input, scoped_id, claim, composing, decorate_from_input, &
        place_and_emit
    use fortui_controls, only: scroll_begin, scroll_end
    use fortui_input, only: input_activated, input_focused
    use fortui_core, only: ui_shortcut
    use fortui_text, only: text_line_height
    implicit none
    private

    public :: number_input, tree_view

contains

    logical function number_input(id, value, min_value, max_value, step, digits, width, enabled) &
            result(changed)
        !! A number typed or stepped: Up and Down in the field and the buttons
        !! beside it add or take `step` (default 1); the value stays within
        !! [`min_value`, `max_value`] and shows `digits` decimals (default 0).
        !! True when `value` changed in this frame.
        character(*), intent(in) :: id
        real, intent(inout) :: value
        real, intent(in), optional :: min_value, max_value, step, width
        integer, intent(in), optional :: digits
        logical, intent(in), optional :: enabled
        type(fortui_context_t), pointer :: ctx
        character(len=:), allocatable :: draft
        real :: lo, hi, dv, old, w, bw, h, typed
        integer :: nd, st, ios
        logical :: focused, submitted, on
        changed = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        lo = -huge(1.0)
        hi = huge(1.0)
        dv = 1.0
        nd = 0
        on = .true.
        if (present(min_value)) lo = min_value
        if (present(max_value)) hi = max_value
        if (present(step)) dv = step
        if (present(digits)) nd = max(0, digits)
        if (present(enabled)) on = enabled
        old = value
        h = ui_control_height()
        bw = real(nint(0.75 * h))
        w = 90.0
        if (present(width)) w = width
        call row_begin(gap=0.0, id=id)
        st = ctx%state(scoped_id("draft"))
        focused = input_focused(ctx%input, scoped_id("field"))
        if (focused .and. allocated(ctx%states(st)%cache_text)) then
            draft = ctx%states(st)%cache_text
        else
            draft = shown(value, nd)
        end if
        if (focused .and. on) then
            if (ui_shortcut("ArrowUp", repeat=.true.)) then
                value = value + dv
                draft = shown(min(hi, max(lo, value)), nd)
            end if
            if (ui_shortcut("ArrowDown", repeat=.true.)) then
                value = value - dv
                draft = shown(min(hi, max(lo, value)), nd)
            end if
        end if
        if (text_input("field", draft, width=max(20.0, w - bw), submitted=submitted, enabled=on)) then
            read (draft, *, iostat=ios) typed
            if (ios == 0 .and. len_trim(draft) > 0) value = typed
        end if
        if (submitted) draft = shown(min(hi, max(lo, value)), nd)
        call column_begin(gap=0.0)
        if (button("up", "", icon="chevron-up", width=bw, height=real(floor(0.5 * h)), enabled=on, &
            tooltip="Increase")) value = value + dv
        if (button("down", "", icon="chevron-down", width=bw, height=h - real(floor(0.5 * h)), &
            enabled=on, tooltip="Decrease")) value = value - dv
        call column_end()
        call row_end()
        value = min(hi, max(lo, value))
        if (nd >= 0) value = real(nint(value * 10.0**nd)) / 10.0**nd
        ctx%states(st)%cache_text = draft
        if (.not. focused) ctx%states(st)%cache_text = shown(value, nd)
        changed = abs(value - old) > 0.0
        if (changed) ctx%followup = .true.
    end function number_input

    logical function tree_view(id, labels, levels, open, selected, height) result(changed)
        !! Items in a tree: `levels` gives each item's depth (1 at the top), so
        !! an item's children are the deeper items that follow it. `open`
        !! keeps which items show their children; a click on the arrow before
        !! an item opens or closes it, a click on the item selects it. True
        !! when the selection changed in this frame.
        character(*), intent(in) :: id, labels(:)
        integer, intent(in) :: levels(:)
        logical, intent(inout) :: open(:)
        integer, intent(inout) :: selected
        real, intent(in), optional :: height
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        integer :: k, n, hidden_below, old
        real :: indent, hgt
        logical :: parent
        changed = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        n = min(size(labels), size(levels), size(open))
        old = selected
        hgt = 300.0
        if (present(height)) hgt = height
        call scroll_begin(id, hgt)
        hidden_below = huge(1)
        do k = 1, n
            ! the children of a closed item are not shown
            if (levels(k) > hidden_below) cycle
            hidden_below = huge(1)
            parent = .false.
            if (k < n) parent = levels(k + 1) > levels(k)
            if (parent .and. .not. open(k)) hidden_below = levels(k)
            node = ui_node_t()
            node%kind = UI_MENU_ITEM
            node%look = "fui-tree"
            node%id = scoped_id("item", k)
            if (.not. claim(ctx, trim(node%id), "tree_view")) cycle
            node%text = trim(labels(k))
            node%body = ""
            node%value = real(max(1, levels(k)))
            node%toggle = parent
            node%active = parent .and. open(k)
            node%checked = k == selected
            node%text_size = label_size()
            node%width = layout_fill_width()
            node%height = text_line_height(label_size()) + 8.0
            call decorate_from_input(ctx, node)
            node%focused = node%hovered
            if (input_activated(ctx%input, trim(node%id))) then
                indent = 16.0 * (levels(k) - 1) + 20.0
                if (parent .and. ctx%input%pointer_x < node%x + indent) then
                    open(k) = .not. open(k)
                    ctx%followup = .true.
                else
                    selected = k
                end if
            end if
            node%active = parent .and. open(k)
            node%checked = k == selected
            call place_and_emit(ctx, node)
        end do
        call scroll_end()
        changed = selected /= old
        if (changed) ctx%followup = .true.
    end function tree_view

    function shown(v, digits) result(s)
        !! `v` with `digits` decimals, without a trailing point.
        real, intent(in) :: v
        integer, intent(in) :: digits
        character(len=:), allocatable :: s
        character(len=32) :: buf
        character(len=16) :: f
        if (digits == 0) then
            write (buf, '(i0)') nint(v)
        else
            write (f, '(a,i0,a)') '(f0.', digits, ')'
            write (buf, f) v
            if (buf(1:1) == '.') buf = '0' // buf
            if (buf(1:2) == '-.') buf = '-0' // buf(2:)
        end if
        s = trim(buf)
    end function shown

end module fortui_fields
