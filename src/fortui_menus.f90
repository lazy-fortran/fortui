module fortui_menus
    !! Menu bars and their menus. Ordinary Fortran describes them every frame:
    !!
    !!     call menu_bar_begin("menubar")
    !!     call menu_begin("&File")
    !!     if (menu_item("&Open...", shortcut="mod+o", icon="document-open")) call open()
    !!     call menu_separator()
    !!     if (menu_item("&Wrap lines", checked=wrap)) wrap = .not. wrap
    !!     call menu_end()
    !!     call menu_bar_end()
    !!
    !! An item is chosen by a click, by Enter on the highlighted item or by its
    !! shortcut, which works whether its menu is open or not, so a command
    !! declared in a menu needs no key binding of its own. `&` marks the access
    !! key: Alt with it opens a menu, and the letter alone chooses an item of
    !! the open menu. F10 opens the first menu, the arrow keys move between
    !! menus and items, Escape closes. While a menu is open it takes every key
    !! and the press that closes it.
    !!
    !! A context menu opens at the pointer when the secondary button is
    !! pressed on the control composed just before it:
    !!
    !!     call page_view_end(...)
    !!     if (context_menu_begin("page-menu")) then
    !!         if (menu_item("Cu&t", shortcut="mod+x")) call cut()
    !!         call context_menu_end()
    !!     end if
    !!
    !! Where the system has a menu bar of its own (macOS), the menus go there
    !! instead of into the window; items are chosen in it and by their
    !! shortcuts as before.
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_frame, only: ui_node_t, UI_MENU_ITEM, UI_SEPARATOR, label_size, ui_control_height, &
        ui_control_padding
    use fortui_layout, only: row_begin, row_end, float_begin, float_end, KIND_POPUP
    use fortui_widgets, only: scoped_id, claim, composing, decorate_from_input, place_and_emit, button
    use fortui_input, only: input_activated, input_key_arrived, input_hovered, input_swallow_keys, &
        KEY_ESCAPE, KEY_ARROW_UP, KEY_ARROW_DOWN, KEY_ARROW_LEFT, KEY_ARROW_RIGHT, KEY_ENTER, &
        KEY_SPACE, KEY_F1
    use fortui_icons, only: icon_known, icon_glyph
    use fortui_text, only: text_width, text_line_height
    use fortui_core, only: ui_shortcut, ui_native_menus
    use fortui_theme, only: theme, STYLE_CLASSIC
    implicit none
    private

    public :: menu_bar_begin, menu_bar_end, menu_begin, menu_end, menu_item, menu_separator
    public :: context_menu_begin, context_menu_end
    public :: ui_shortcut_text, menu_label
    public :: toolbar_begin, toolbar_end, tool_button, toolbar_separator

    ! What the bar being composed knows: its state, the menu number, whether
    ! that menu is open, its items so far and the widest of them.
    integer, save :: bar = 0, menu_k = 0, item_n = 0, enter_item = 0
    logical, save :: open_now = .false.
    real, save :: widest = 0.0, popup_w = 0.0, bar_box(4) = 0.0
    character(len=1), save :: typed = ""
    integer, save :: title_state = 0, item_sep = 0, tool_sep = 0
    ! The bar goes to the system menu bar: its description so far and the
    ! last item's tag.
    logical, save :: native = .false.
    character(len=:), allocatable, save :: spec
    integer, save :: tag = 0

    ! Pixels between an item's label and its shortcut.
    real, parameter :: SHORTCUT_GAP = 32.0

contains

    subroutine menu_bar_begin(id)
        !! A row of menus. The bar keeps which menu is open and which item is
        !! highlighted between frames.
        character(*), intent(in) :: id
        type(fortui_context_t), pointer :: ctx
        integer :: open, n_menus, n_items, hl
        ctx => get_default_context()
        bar = 0
        if (.not. composing(ctx)) return
        native = ui_native_menus()
        spec = ""
        tag = 0
        if (native) then
            bar = -1
            return
        end if
        call row_begin(gap=0.0, id=id, look="fui-menubar")
        bar = ctx%state(scoped_id("bar"))
        menu_k = 0
        enter_item = 0
        typed = ""
        bar_box = [huge(1.0), huge(1.0), -huge(1.0), -huge(1.0)]
        associate (st => ctx%states(bar))
            open = st%caret
            n_menus = st%cache_count
            n_items = st%wraps
            hl = nint(st%scroll)
            if (input_key_arrived(ctx%input, KEY_F1 + 9)) then
                if (open > 0) then
                    open = 0
                else if (n_menus > 0) then
                    open = 1
                    hl = 1
                end if
            else if (open > 0) then
                if (input_key_arrived(ctx%input, KEY_ESCAPE)) open = 0
                if (n_menus > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_LEFT)) then
                    open = modulo(open - 2, n_menus) + 1
                    hl = 1
                end if
                if (n_menus > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_RIGHT)) then
                    open = modulo(open, n_menus) + 1
                    hl = 1
                end if
                if (n_items > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_DOWN)) &
                    hl = modulo(hl, n_items) + 1
                if (n_items > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_UP)) &
                    hl = modulo(hl - 2, n_items) + 1
                if (input_key_arrived(ctx%input, KEY_ENTER) .or. &
                    input_key_arrived(ctx%input, KEY_SPACE)) enter_item = hl
                if (ctx%input%text_len > 0) typed = lower(ctx%input%text(1:1))
            end if
            if (open /= st%caret .or. hl /= nint(st%scroll)) ctx%followup = .true.
            if (open > 0 .or. st%caret > 0) call input_swallow_keys(ctx%input)
            st%caret = open
            st%scroll = real(hl)
        end associate
    end subroutine menu_bar_begin

    subroutine menu_bar_end()
        !! Close the bar; a press outside the bar and the open menu closes it.
        type(fortui_context_t), pointer :: ctx
        ctx => get_default_context()
        if (.not. composing(ctx) .or. bar == 0) return
        if (native) then
            ctx%current_frame%menu_spec = spec
            bar = 0
            return
        end if
        associate (st => ctx%states(bar))
            st%cache_count = menu_k
            if (st%caret > menu_k) st%caret = 0
            if (st%caret > 0 .and. ctx%input%pointer_pressed) then
                if (.not. input_hovered(ctx%input, st%bounds(1), st%bounds(2), st%bounds(3), &
                    st%bounds(4)) .and. .not. input_hovered(ctx%input, bar_box(1), bar_box(2), &
                    bar_box(3) - bar_box(1), bar_box(4) - bar_box(2))) then
                    st%caret = 0
                    ctx%input%pointer_pressed = .false.
                    ctx%input%active_id = ""
                    ctx%followup = .true.
                end if
            end if
        end associate
        call row_end()
        bar = 0
    end subroutine menu_bar_end

    subroutine menu_begin(label, enabled)
        !! A menu of the bar, its items composed until `menu_end`. `label` may
        !! mark its access key with `&`.
        character(*), intent(in) :: label
        logical, intent(in), optional :: enabled
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        character(len=:), allocatable :: shown
        integer :: key_at
        real :: pad
        ctx => get_default_context()
        open_now = .false.
        if (.not. composing(ctx) .or. bar == 0) return
        menu_k = menu_k + 1
        call menu_label(label, shown, key_at)
        if (native) then
            spec = spec // "M" // achar(9) // plain(shown) // achar(10)
            return
        end if
        node%kind = UI_MENU_ITEM
        node%look = "fui-menubar"
        node%id = scoped_id("menu", menu_k)
        if (.not. claim(ctx, trim(node%id), "menu_begin")) return
        node%text = shown
        node%caret = key_at
        node%text_size = label_size()
        pad = 0.75 * ui_control_padding()
        node%width = text_width(shown, node%text_size) + 2.0 * pad
        node%height = ui_control_height()
        if (present(enabled)) node%disabled = .not. enabled
        call decorate_from_input(ctx, node)
        title_state = ctx%state(trim(node%id))
        associate (st => ctx%states(bar))
            if (.not. node%disabled) then
                if (key_at > 0) then
                    if (ui_shortcut("alt+" // lower(shown(key_at:key_at)))) then
                        st%caret = menu_k
                        st%scroll = 1.0
                    end if
                end if
                ! The press has already opened the menu when its release activates.
                if ((node%hovered .and. ctx%input%pointer_pressed) .or. &
                    (input_activated(ctx%input, trim(node%id)) .and. &
                    .not. ctx%input%pointer_released)) then
                    if (st%caret == menu_k) then
                        st%caret = 0
                    else
                        st%caret = menu_k
                        st%scroll = 0.0
                    end if
                    ctx%input%pointer_pressed = .false.
                    ctx%followup = .true.
                else if (node%hovered .and. st%caret > 0 .and. st%caret /= menu_k) then
                    st%caret = menu_k
                    st%scroll = 0.0
                    ctx%followup = .true.
                end if
            end if
            node%checked = st%caret == menu_k
            open_now = node%checked
        end associate
        call place_and_emit(ctx, node)
        bar_box(1) = min(bar_box(1), node%x)
        bar_box(2) = min(bar_box(2), node%y)
        bar_box(3) = max(bar_box(3), node%x + node%width)
        bar_box(4) = max(bar_box(4), node%y + node%height)
        if (.not. open_now) return
        item_n = 0
        item_sep = 0
        widest = 0.0
        popup_w = max(ctx%states(title_state)%cache_width, node%width, 120.0)
        call float_begin(tail(trim(node%id)) // ".list", node%x, node%y + node%height, popup_w, KIND_POPUP, &
            look="fui-menu")
    end subroutine menu_begin

    logical function context_menu_begin(id, opened) result(open)
        !! True while the context menu `id` is open: a press of the secondary
        !! button on the control composed last opens it at the pointer, and
        !! its items follow until `context_menu_end`. `opened` is true in the
        !! frame it opens, for an application that first puts its caret or
        !! selection where the pointer is.
        character(*), intent(in) :: id
        logical, intent(out), optional :: opened
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: target
        integer :: st, hl, n_items
        real :: x, y, bw, bh
        open = .false.
        if (present(opened)) opened = .false.
        ctx => get_default_context()
        if (.not. composing(ctx) .or. bar /= 0) return
        st = ctx%state(scoped_id(id))
        if (ctx%current_frame%count > 0) then
            target = ctx%current_frame%nodes(ctx%current_frame%count)
            if (ctx%input%secondary_pressed .and. input_hovered(ctx%input, target%x, target%y, &
                target%width, target%height)) then
                ctx%states(st)%caret = 1
                ctx%states(st)%scroll = 0.0
                ctx%states(st)%anchor = ctx%input%pointer_x
                ctx%states(st)%content = ctx%input%pointer_y
                ctx%states(st)%bounds = 0.0
                ctx%followup = .true.
                if (present(opened)) opened = .true.
            end if
        end if
        associate (s => ctx%states(st))
            if (s%caret == 0) return
            hl = nint(s%scroll)
            n_items = s%wraps
            if (input_key_arrived(ctx%input, KEY_ESCAPE)) s%caret = 0
            if (n_items > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_DOWN)) hl = modulo(hl, n_items) + 1
            if (n_items > 0 .and. input_key_arrived(ctx%input, KEY_ARROW_UP)) hl = modulo(hl - 2, n_items) + 1
            enter_item = 0
            if (input_key_arrived(ctx%input, KEY_ENTER) .or. input_key_arrived(ctx%input, KEY_SPACE)) &
                enter_item = hl
            typed = ""
            if (ctx%input%text_len > 0) typed = lower(ctx%input%text(1:1))
            if (ctx%input%pointer_pressed .and. s%bounds(3) > 0.0) then
                if (.not. input_hovered(ctx%input, s%bounds(1), s%bounds(2), s%bounds(3), s%bounds(4))) then
                    s%caret = 0
                    ctx%input%pointer_pressed = .false.
                    ctx%input%active_id = ""
                end if
            end if
            if (hl /= nint(s%scroll)) ctx%followup = .true.
            s%scroll = real(hl)
            call input_swallow_keys(ctx%input)
            if (s%caret == 0) then
                ctx%followup = .true.
                return
            end if
            ! inside the window, flipped above or left of the pointer where it does not fit
            bw = max(s%cache_width, 120.0)
            bh = max(s%bounds(4), 0.0)
            x = s%anchor
            y = s%content
            if (x + bw > real(ctx%input%width)) x = max(0.0, x - bw)
            if (y + bh > real(ctx%input%height)) y = max(0.0, y - bh)
        end associate
        bar = st
        title_state = st
        native = .false.
        open_now = .true.
        item_n = 0
        item_sep = 0
        widest = 0.0
        popup_w = bw
        call float_begin(id // ".list", x, y, popup_w, KIND_POPUP, look="fui-menu")
        open = .true.
    end function context_menu_begin

    subroutine context_menu_end()
        !! Close the context menu begun last.
        type(fortui_context_t), pointer :: ctx
        real :: bounds(4)
        ctx => get_default_context()
        if (.not. composing(ctx) .or. bar == 0 .or. .not. open_now) return
        call float_end(bounds)
        associate (s => ctx%states(bar))
            s%bounds = bounds
            s%wraps = item_n
            if (abs(s%cache_width - widest) > 0.5) then
                s%cache_width = widest
                ctx%followup = .true.
            end if
        end associate
        open_now = .false.
        bar = 0
    end subroutine context_menu_end

    subroutine menu_end()
        !! Close the menu begun last.
        type(fortui_context_t), pointer :: ctx
        real :: bounds(4)
        ctx => get_default_context()
        if (.not. composing(ctx) .or. bar == 0 .or. .not. open_now) return
        call float_end(bounds)
        ctx%states(bar)%bounds = bounds
        ctx%states(bar)%wraps = item_n
        if (abs(ctx%states(title_state)%cache_width - widest) > 0.5) then
            ctx%states(title_state)%cache_width = widest
            ctx%followup = .true.
        end if
        open_now = .false.
    end subroutine menu_end

    logical function menu_item(label, shortcut, icon, checked, enabled) result(chosen)
        !! An item of the open menu; true when it is chosen in this frame.
        !! `shortcut` is a chord as for `ui_shortcut` ("mod+s"), shown at the
        !! right and pressed also while the menu is closed. `checked` gives the
        !! item a check mark when true; `icon` names a symbol shown before the
        !! label.
        character(*), intent(in) :: label
        character(*), intent(in), optional :: shortcut, icon
        logical, intent(in), optional :: checked, enabled
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        character(len=:), allocatable :: shown
        integer :: key_at, flags
        logical :: on, fresh_hover
        chosen = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        on = .true.
        if (present(enabled)) on = enabled
        call menu_label(label, shown, key_at)
        if (present(shortcut) .and. on) then
            if (len_trim(shortcut) > 0) chosen = ui_shortcut(trim(shortcut), label=shown)
        end if
        if (native .and. bar /= 0) then
            tag = tag + 1
            if (on .and. ctx%input%menu_tag == tag) chosen = .true.
            flags = merge(1, 0, .not. on)
            if (present(checked)) then
                if (checked) flags = flags + 2
            end if
            spec = spec // "I" // achar(9) // itoa(tag) // achar(9) // itoa(flags) // achar(9)
            if (present(shortcut)) then
                spec = spec // system_key(shortcut)
            else
                spec = spec // achar(9) // "0"
            end if
            spec = spec // achar(9) // plain(shown) // achar(10)
            return
        end if
        if (bar == 0 .or. .not. open_now) return
        item_n = item_n + 1
        node%kind = UI_MENU_ITEM
        node%id = scoped_id("item", item_n)
        if (.not. claim(ctx, trim(node%id), "menu_item")) return
        node%text = shown
        node%caret = key_at
        node%body = ""
        if (present(shortcut)) node%body = ui_shortcut_text(trim(shortcut))
        if (present(icon)) then
            if (icon_known(icon)) then
                node%icon = icon
                node%glyph = icon_glyph(icon)
            end if
        end if
        if (present(checked)) then
            node%toggle = .true.
            node%checked = checked
        end if
        node%disabled = .not. on
        node%text_size = label_size()
        widest = max(widest, item_width(node))
        node%width = popup_w
        node%height = item_height()
        call decorate_from_input(ctx, node)
        associate (st => ctx%states(bar))
            fresh_hover = node%hovered .and. (abs(ctx%input%pointer_dx) + abs(ctx%input%pointer_dy) > 0.0 &
                .or. ctx%input%pointer_pressed)
            if (fresh_hover .and. nint(st%scroll) /= item_n) then
                st%scroll = real(item_n)
                ctx%followup = .true.
            end if
            node%focused = nint(st%scroll) == item_n
            if (on) then
                if (input_activated(ctx%input, trim(node%id))) chosen = .true.
                if (enter_item == item_n) chosen = .true.
                if (key_at > 0 .and. len(typed) > 0) then
                    if (typed /= " " .and. lower(shown(key_at:key_at)) == typed) chosen = .true.
                end if
            end if
            if (chosen) then
                st%caret = 0
                ctx%followup = .true.
            end if
        end associate
        call place_and_emit(ctx, node)
    end function menu_item

    subroutine menu_separator()
        !! A line between groups of items.
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        ctx => get_default_context()
        if (.not. composing(ctx) .or. bar == 0) return
        if (native) then
            spec = spec // "S" // achar(10)
            return
        end if
        if (.not. open_now) return
        node%kind = UI_SEPARATOR
        item_sep = item_sep + 1
        node%id = scoped_id("sep", item_sep)
        node%width = popup_w
        node%height = max(5.0, nint(0.25 * item_height()) * 1.0)
        call place_and_emit(ctx, node)
    end subroutine menu_separator

    ! --- toolbars -------------------------------------------------------------------

    subroutine toolbar_begin(id)
        !! A row of tool buttons, continued on a further line when it does not
        !! fit: flat buttons that rise under the pointer in classic, subtle
        !! buttons in Fluent.
        character(*), intent(in) :: id
        call row_begin(merge(0.0, 4.0, theme%kind == STYLE_CLASSIC), id=id, look="fui-toolbar", &
            wrap=.true.)
        tool_sep = 0
    end subroutine toolbar_begin

    subroutine toolbar_end()
        call row_end()
    end subroutine toolbar_end

    logical function tool_button(id, label, icon, key, enabled, pressed, shortcut) result(clicked)
        !! A command of a toolbar: its icon, with `label` (and the shortcut's
        !! text) as tooltip; the label instead where the icon is unknown.
        !! `pressed` latches it (a tool, a view).
        character(*), intent(in) :: id, label, icon
        integer, intent(in), optional :: key
        logical, intent(in), optional :: enabled, pressed
        character(*), intent(in), optional :: shortcut
        character(len=:), allocatable :: tip
        real :: h, w
        tip = label
        if (present(shortcut)) tip = label // " (" // ui_shortcut_text(shortcut) // ")"
        h = tool_height()
        w = merge(h + 1.0, h, theme%kind == STYLE_CLASSIC)
        if (icon_known(icon)) then
            clicked = button(id, "", key=key, width=w, height=h, enabled=enabled, pressed=pressed, &
                tooltip=tip, icon=icon, look="fui-tool")
        else
            clicked = button(id, label, key=key, height=h, enabled=enabled, pressed=pressed, &
                tooltip=tip, look="fui-tool")
        end if
    end function tool_button

    subroutine toolbar_separator()
        !! A line between groups of tool buttons.
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        node%kind = UI_SEPARATOR
        node%look = "fui-tool"
        tool_sep = tool_sep + 1
        node%id = scoped_id("sep", tool_sep)
        node%width = merge(8.0, 9.0, theme%kind == STYLE_CLASSIC)
        node%height = tool_height()
        call place_and_emit(ctx, node)
    end subroutine toolbar_separator

    real function tool_height()
        !! 22 x 23 in classic (as Windows 95 toolbars), else a control's height.
        if (theme%kind == STYLE_CLASSIC) then
            tool_height = 22.0
        else
            tool_height = ui_control_height()
        end if
        tool_height = max(tool_height, theme%icon + 6.0)
    end function tool_height

    real function item_height()
        item_height = max(text_line_height(label_size()) + 6.0, 0.8 * ui_control_height())
    end function item_height

    real function item_width(node)
        !! A column for check marks and icons, the label, the shortcut.
        type(ui_node_t), intent(in) :: node
        item_width = 2.0 * ui_control_padding() + 1.25 * node%text_size + 8.0 + &
            text_width(node%text, node%text_size)
        if (len(node%body) > 0) item_width = item_width + SHORTCUT_GAP + &
            text_width(node%body, node%text_size)
    end function item_width

    subroutine menu_label(label, shown, key_at)
        !! `label` without its `&` and the byte of the access key it marks (0:
        !! none); `&&` is a literal ampersand.
        character(*), intent(in) :: label
        character(len=:), allocatable, intent(out) :: shown
        integer, intent(out) :: key_at
        integer :: k
        shown = ""
        key_at = 0
        k = 1
        do while (k <= len(label))
            if (label(k:k) == "&" .and. k < len(label)) then
                if (label(k + 1:k + 1) /= "&" .and. key_at == 0) key_at = len(shown) + 1
                shown = shown // label(k + 1:k + 1)
                k = k + 2
            else
                shown = shown // label(k:k)
                k = k + 1
            end if
        end do
    end subroutine menu_label

    function ui_shortcut_text(chord) result(s)
        !! A chord as the platform writes it: "Ctrl+Shift+S", on macOS "⇧⌘S".
        character(*), intent(in) :: chord
        character(len=:), allocatable :: s, part, mods, key
        integer :: a, b
        logical :: mac
#ifdef __APPLE__
        mac = .true.
#else
        mac = .false.
#endif
        mods = ""
        key = ""
        a = 1
        do while (a <= len(chord))
            b = index(chord(a:), "+")
            if (b == 0 .or. a + b - 1 == len(chord)) then
                part = chord(a:)
                a = len(chord) + 1
            else
                part = chord(a:a + b - 2)
                a = a + b
            end if
            select case (lower(part))
            case ("mod", "meta")
                mods = mods // pick("⌘", "Ctrl+")
            case ("ctrl")
                mods = mods // pick("⌃", "Ctrl+")
            case ("shift")
                mods = mods // pick("⇧", "Shift+")
            case ("alt")
                mods = mods // pick("⌥", "Alt+")
            case ("arrowup")
                key = pick("↑", "Up")
            case ("arrowdown")
                key = pick("↓", "Down")
            case ("arrowleft")
                key = pick("←", "Left")
            case ("arrowright")
                key = pick("→", "Right")
            case ("pageup")
                key = "PgUp"
            case ("pagedown")
                key = "PgDn"
            case ("delete")
                key = pick("⌦", "Del")
            case ("backspace")
                key = pick("⌫", "Backspace")
            case ("enter")
                key = pick("↩", "Enter")
            case ("escape")
                key = pick("⎋", "Esc")
            case ("space")
                key = "Space"
            case default
                key = part
                if (len(key) == 1) key = upper(key)
            end select
        end do
        if (mac) then
            ! macOS orders its symbols Control, Option, Shift, Command.
            s = mac_order(mods) // key
        else
            s = mods // key
        end if
    contains
        function pick(on_mac, elsewhere) result(t)
            character(*), intent(in) :: on_mac, elsewhere
            character(len=:), allocatable :: t
            if (mac) then
                t = on_mac
            else
                t = elsewhere
            end if
        end function pick
    end function ui_shortcut_text

    function mac_order(mods) result(s)
        character(*), intent(in) :: mods
        character(len=:), allocatable :: s
        s = ""
        if (index(mods, "⌃") > 0) s = s // "⌃"
        if (index(mods, "⌥") > 0) s = s // "⌥"
        if (index(mods, "⇧") > 0) s = s // "⇧"
        if (index(mods, "⌘") > 0) s = s // "⌘"
    end function mac_order

    function system_key(chord) result(f)
        !! The key and modifier fields of a system menu item for `chord`
        !! (empty for chords of two keys): "s<tab>9" for mod+shift+s on macOS.
        character(*), intent(in) :: chord
        character(len=:), allocatable :: f, part, key
        integer :: a, b, mods
        f = achar(9) // "0"
        if (index(trim(chord), " ") > 0 .or. len_trim(chord) == 0) return
        mods = 0
        key = ""
        a = 1
        do while (a <= len_trim(chord))
            b = index(chord(a:len_trim(chord)), "+")
            if (b == 0 .or. a + b - 1 == len_trim(chord)) then
                part = chord(a:len_trim(chord))
                a = len_trim(chord) + 1
            else
                part = chord(a:a + b - 2)
                a = a + b
            end if
            select case (lower(part))
            case ("mod", "meta")
                mods = ior(mods, 8)
            case ("ctrl")
                mods = ior(mods, 2)
            case ("alt")
                mods = ior(mods, 4)
            case ("shift")
                mods = ior(mods, 1)
            case ("arrowup", "arrowdown", "arrowleft", "arrowright")
                key = lower(part(6:))
            case default
                key = lower(part)
            end select
        end do
        f = key // achar(9) // itoa(mods)
    end function system_key

    function plain(s) result(t)
        !! `s` without the tabs and line ends that separate the description.
        character(*), intent(in) :: s
        character(len=len(s)) :: t
        integer :: i
        t = s
        do i = 1, len(s)
            if (s(i:i) == achar(9) .or. s(i:i) == achar(10) .or. s(i:i) == achar(13)) t(i:i) = " "
        end do
    end function plain

    function itoa(v) result(s)
        integer, intent(in) :: v
        character(len=:), allocatable :: s
        character(len=16) :: buf
        write (buf, '(i0)') v
        s = trim(buf)
    end function itoa

    function tail(full) result(t)
        !! The last part of a scoped id, which composes it again in its scope.
        character(*), intent(in) :: full
        character(len=:), allocatable :: t
        t = full(index(full, '/', back=.true.) + 1:)
    end function tail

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

    pure function upper(s) result(t)
        character(*), intent(in) :: s
        character(len=len(s)) :: t
        integer :: i, c
        t = s
        do i = 1, len(s)
            c = iachar(s(i:i))
            if (c >= 97 .and. c <= 122) t(i:i) = achar(c - 32)
        end do
    end function upper

end module fortui_menus
