module fortui_widgets
    !! Backend-free immediate composition widgets.
    !!
    !! Identity: a widget id is scoped by the enclosing containers that carry an id
    !! (split_begin, column_begin(id=...)); `key=` distinguishes widgets created in a
    !! loop. The resulting identity "scope/id#key" must be unique in a frame;
    !! duplicates are reported and skipped. Static text needs no id.
    !!
    !! A widget that reports consumed input (activation, toggle, changed value,
    !! canvas click) schedules one follow-up frame, so state changed by the inline
    !! handler becomes visible without the application requesting a frame.
    use iso_fortran_env, only: int32, int64
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_frame, only: ui_node_t, canvas_view_t, ui_label_t, ui_run_t, ui_rect_t, UI_TEXT, UI_BUTTON, UI_LINK, &
        UI_SLIDER, UI_CHECKBOX, UI_TAB, UI_CANVAS, UI_SCROLL_TEXT, UI_TEXT_INPUT, UI_TEXT_AREA, UI_LIST_BOX, &
        LAYER_VERTICES, LAYER_IMAGE, ui_scroll_padding, ui_scrollbar_width, ui_input_padding, &
        ui_control_padding, ui_control_height, ui_control_min_width, ui_check_size, &
        ui_check_gap, ui_tab_height, label_size, style_size, style_weight, WIDTH_NATURAL, &
        WIDTH_FIXED, WIDTH_FILL, UI_TONE_LINK, UI_TONE_NORMAL
    use fortui_layout, only: layout_get_cursor, layout_advance, layout_available, &
        layout_scope, layout_fill_width, layout_place, layout_note_node, row_begin, row_end, &
        layout_marks, layout_node_view
    use fortui_input, only: input_activated, input_focused, input_active, input_hovered, &
        input_wheel_for, input_wheel_x_for, KEY_ARROW_LEFT, KEY_ARROW_RIGHT, KEY_ARROW_UP, KEY_ARROW_DOWN, &
        KEY_BACKSPACE, KEY_DELETE, KEY_HOME, KEY_END, KEY_ENTER, KEY_PAGE_UP, KEY_PAGE_DOWN, &
        input_host_value, input_host_submitted, key_press_t, MOD_CTRL, MOD_META, MOD_SHIFT, MOD_ALT
    use fortui_scroll, only: scroll_by_bar
    use fortui_canvas, only: canvas_events_t, canvas_to_world
    use fortui_text, only: text_width, text_line_height, text_wrap, text_caret_from_x, &
        utf8_boundary, utf8_prev, utf8_next, word_prev, word_next, text_masked, ui_str, text_cell_size
    use fortui_error, only: report_error
    use fortui_theme, only: cell_font_family, theme
    use fortui_icons, only: icon_known, icon_glyph
    use fortui_mesh, only: canvas_camera_t
    implicit none
    private

    integer, parameter :: MAX_ID = 96
    integer, parameter :: UI_BODY_STYLE = 1

    interface slider
        !! slider(id, lo, hi, value [, step, key, width, enabled, label]) for real or
        !! integer values; returns whether `value` changed.
        module procedure slider_real, slider_int
    end interface slider

    interface canvas_points
        !! Self-contained: canvas_points(key, generation, xy, rgba, ...).
        !! Shared vertices: canvas_points(key, vertices, rgba, ...).
        module procedure canvas_points_own, canvas_points_shared
    end interface canvas_points

    interface canvas_lines
        !! Self-contained: canvas_lines(key, generation, xy, rgba, segments, ...).
        !! Shared vertices: canvas_lines(key, vertices, segments, rgba, ...).
        module procedure canvas_lines_own, canvas_lines_shared
    end interface canvas_lines

    public :: text, button, link, slider, checkbox, tabs, list_box
    public :: canvas_begin, canvas_end, canvas_vertices, canvas_points, canvas_lines, canvas_mesh
    public :: canvas_run, canvas_rect, canvas_path, canvas_clip, canvas_unclip
    public :: canvas_label, canvas_image, canvas_image_lent, canvas_texture, canvas_sprites, canvas_cells, canvas_keys, ui_cell_metrics, ui_set_cell_font, scroll_text, text_input, ui_focus, ui_reveal, ui_has_focus

    ! Space on each side of a tab's label.
    real, parameter :: TAB_PADDING = 14.0
    ! Space between a symbol and its label.
    real, parameter, public :: ICON_GAP = 6.0

    ! For the modules of further controls (fortui_controls).
    public :: scoped_id, claim, composing, resolve_width, width_mode, set_enabled
    public :: decorate_from_input, place_and_emit, emit_at_current_position, icon_size
    public :: parse_number, style_weight_label

contains

    integer function style_weight_label() result(weight)
        !! Font weight of control labels in the current theme.
        weight = style_weight(6)
    end function style_weight_label

    ! --- identity --------------------------------------------------------------

    function scoped_id(id, key) result(full)
        !! "scope/id" or "scope/id#key" (at most MAX_ID characters).
        character(*), intent(in) :: id
        integer, intent(in), optional :: key
        character(len=:), allocatable :: full, scope

        scope = layout_scope()
        if (len(scope) > 0) then
            full = scope // "/" // trim(id)
        else
            full = trim(id)
        end if
        if (present(key)) full = full // "#" // ui_str(key)
        if (len(full) > MAX_ID) full = full(1:MAX_ID)
    end function scoped_id

    logical function claim(ctx, full, proc)
        !! Whether `full` is still unused in the current frame (else reported).
        type(fortui_context_t), intent(inout) :: ctx
        character(*), intent(in) :: full, proc

        claim = ctx%current_frame%find(full) == 0
        if (.not. claim) call ctx%report_duplicate(full, proc)
    end function claim

    logical function composing(ctx)
        type(fortui_context_t), pointer, intent(in) :: ctx
        composing = associated(ctx)
        if (composing) composing = ctx%in_frame
    end function composing

    real function resolve_width(width, natural) result(w)
        !! Explicit width, UI_FILL (remaining container width) or the natural width.
        real, intent(in), optional :: width
        real, intent(in) :: natural

        w = natural
        if (.not. present(width)) return
        if (width < 0.0) then
            w = layout_fill_width()
        else
            w = width
        end if
    end function resolve_width

    pure real function parse_number(s, fallback) result(v)
        !! A decimal number as browsers write it ("-12.5", "3e-2"); `fallback` when
        !! it is not one. Written out, so no formatted I/O is needed.
        character(*), intent(in) :: s
        real, intent(in) :: fallback
        integer :: i, n, e, esign, digits
        real :: sign, scale
        character :: ch

        v = 0.0
        sign = 1.0
        scale = 0.0
        e = 0
        esign = 1
        digits = 0
        n = len_trim(s)
        i = 1
        if (i <= n) then
            if (s(i:i) == '-' .or. s(i:i) == '+') then
                if (s(i:i) == '-') sign = -1.0
                i = i + 1
            end if
        end if
        do while (i <= n)
            ch = s(i:i)
            if (ch >= '0' .and. ch <= '9') then
                digits = digits + 1
                if (scale > 0.0) then
                    v = v + scale * real(iachar(ch) - 48)
                    scale = scale * 0.1
                else
                    v = 10.0 * v + real(iachar(ch) - 48)
                end if
            else if (ch == '.' .and. scale == 0.0) then
                scale = 0.1
            else if (ch == 'e' .or. ch == 'E') then
                i = i + 1
                if (i <= n) then
                    if (s(i:i) == '-' .or. s(i:i) == '+') then
                        if (s(i:i) == '-') esign = -1
                        i = i + 1
                    end if
                end if
                do while (i <= n)
                    if (s(i:i) < '0' .or. s(i:i) > '9') exit
                    e = 10 * e + iachar(s(i:i)) - 48
                    i = i + 1
                end do
                exit
            else
                v = fallback
                return
            end if
            i = i + 1
        end do
        if (digits == 0 .or. i <= n) then
            v = fallback
            return
        end if
        v = sign * v * 10.0**(esign * e)
    end function parse_number

    pure integer function width_mode(width)
        real, intent(in), optional :: width
        width_mode = WIDTH_NATURAL
        if (.not. present(width)) return
        width_mode = WIDTH_FIXED
        if (width < 0.0) width_mode = WIDTH_FILL
    end function width_mode

    ! --- static and simple controls ------------------------------------------------

    subroutine text(value, style, size, width, ellipsis, id, tone, ends, tones, look, &
            anchor, picked, wrap)
        !! Static text. `style` is a token (UI_BODY default, UI_CAPTION, UI_HEADING,
        !! UI_TITLE, UI_CODE); `tone` a UI_TONE_* token for its colour; `size`
        !! overrides its logical size. With `ellipsis`, text wider than `width`
        !! (default: the remaining container width) is shortened with an ellipsis by
        !! the backend. `id` is only needed for later reference.
        !! With `wrap`, text wider than `width` goes on in further lines, broken at
        !! spaces and at line ends.
        !! With `ends` and `tones` the text is rich: run k ends at byte ends(k) and
        !! has tone tones(k) (highlighted code, emphasis, links).
        !! With `picked`, which needs an `id`, the runs of tone UI_TONE_LINK are
        !! links inside the text: `picked` is the run activated in this frame, else
        !! 0. Only the browser offers them so far.
        !! `look` names the element for the page's styles and `anchor` is its address
        !! in the page: hosts that render HTML emit them as the attributes
        !! `data-look` and `id`, so "#anchor" in a location scrolls to the element;
        !! other hosts ignore both. Neither is scoped by containers. Control
        !! characters are dropped, and a look keeps 32 and an anchor 64 bytes of
        !! whole characters. An anchor must be free of spaces and unique in the
        !! page: a second element with the same anchor is reported and gets none,
        !! and the ids of the page's own markup (the root element the application
        !! is mounted in, say) are taken too, since a page has one set of ids and
        !! the page's styles for such an id would apply to the element.
        character(*), intent(in) :: value
        integer, intent(in), optional :: style
        real, intent(in), optional :: size, width
        logical, intent(in), optional :: ellipsis, wrap
        character(*), intent(in), optional :: id
        integer, intent(in), optional :: tone
        integer, intent(in), optional :: ends(:), tones(:)
        character(*), intent(in), optional :: look, anchor
        integer, intent(out), optional :: picked

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        character(len=:), allocatable :: run
        integer :: ios

        if (present(picked)) picked = 0
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        node%kind = UI_TEXT
        call layout_marks(look, anchor, node%look, node%anchor)
        if (present(tone)) node%tone = tone
        if (present(ends) .and. present(tones)) then
            ! `size` is the text size argument here.
            node%run_end = ends(1:min(ubound(ends, 1), ubound(tones, 1)))
            node%run_tone = tones(1:ubound(node%run_end, 1))
        end if
        if (present(id)) then
            node%id = scoped_id(id)
            if (.not. claim(ctx, trim(node%id), "text")) return
            if (present(picked)) then
                node%pickable = .true.
                if (input_host_value(ctx%input, trim(node%id), run)) then
                    read (run, *, iostat=ios) picked
                    if (ios /= 0) picked = 0
                    ctx%followup = .true.
                end if
            end if
        end if
        node%text = value
        if (present(style)) node%style = style
        node%text_size = style_size(node%style)
        if (present(size)) node%text_size = max(1.0, size)
        node%width = resolve_width(width, &
            text_width(value, node%text_size, style_weight(node%style)))
        node%width_mode = width_mode(width)
        if (present(ellipsis)) node%ellipsis = ellipsis
        if (node%ellipsis .and. .not. present(width)) &
            node%width = min(node%width, layout_fill_width())
        node%height = text_line_height(node%text_size)
        if (present(wrap)) then
            if (wrap) call wrap_node(node, present(width))
        end if
        call place_and_emit(ctx, node)
    end subroutine text

    subroutine wrap_node(node, has_width)
        !! The lines of a text that is wider than its place. Browsers break it
        !! themselves within the width.
        type(ui_node_t), intent(inout) :: node
        logical, intent(in) :: has_width
        real :: room, stretch
        if (.not. has_width) node%width = min(node%width, layout_fill_width())
        ! The lines are measured in the regular face, which is narrower than a strong one.
        room = max(1.0, node%width)
        stretch = 1.0
        if (len_trim(node%text) > 0) stretch = text_width(trim(node%text), node%text_size, style_weight(node%style)) / &
            max(1.0, text_width(trim(node%text), node%text_size))
        call text_wrap(trim(node%text), room / max(1.0, stretch) + 0.5, node%text_size, .false., node%lines, &
            node%line_count, node%height)
        node%width_mode = WIDTH_FIXED
    end subroutine wrap_node

    logical function list_box(id, items, selected, activated, width, height, tones, lead, &
            lead_tones, style, run_ends, run_tones, label) result(changed)
        !! A single selection, with wheel, pointer and keyboard navigation.
        !! `tones(k)` colours item k; its first `lead(k)` bytes (a status, a
        !! hash, a marker) take `lead_tones(k)` instead. For more colours,
        !! item k is cut at the byte ends `run_ends(:, k)` (rising; 0 ends the
        !! list) and run j takes `run_tones(j, k)`; the rest of the item keeps
        !! `tones(k)`. `style` UI_CODE shows the items monospaced (diffs, logs).
        !! `label` names the list for assistive technology.
        character(*), intent(in) :: id, items(:)
        integer, intent(inout) :: selected
        logical, intent(out), optional :: activated
        real, intent(in), optional :: width, height
        integer, intent(in), optional :: tones(:), lead(:), lead_tones(:), style
        integer, intent(in), optional :: run_ends(:, :), run_tones(:, :)
        character(*), intent(in), optional :: label
        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        real :: aw, ah, lh, pad, wheel, total
        integer :: st, k, old, ios, picked, first
        logical :: go, reveal, on_bar
        character(:), allocatable :: typed
        changed = .false.
        if (present(activated)) activated = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        node%kind = UI_LIST_BOX
        node%id = scoped_id(id)
        if (.not. claim(ctx, trim(node%id), "list_box")) return
        node%focusable = .true.
        if (present(label)) node%name = label
        node%text_size = label_size()
        if (present(style)) then
            node%text_size = style_size(style)
            ! Hosts with their own lists choose the font by it (UI_CODE: monospaced).
            node%style = style
        end if
        node%width_mode = width_mode(width)
        call layout_get_cursor(node%x, node%y)
        call layout_available(aw, ah)
        node%width = resolve_width(width, aw)
        node%height = ah
        if (present(height)) node%height = max(1.0, height)
        call decorate_from_input(ctx, node)
        st = ctx%state(trim(node%id))
        lh = text_line_height(node%text_size)
        pad = ui_scroll_padding()
        old = selected
        go = .false.
        reveal = .false.
        if (input_host_value(ctx%input, trim(node%id), typed)) then
            read(typed, *, iostat=ios) picked
            if (ios == 0) selected = picked
        end if
        associate(inp => ctx%input, state => ctx%states(st))
            wheel = input_wheel_for(inp, trim(node%id))
            state%scroll = max(0.0, state%scroll - wheel * 3.0 * lh)
            total = size(items) * lh + 2 * pad
            on_bar = total > node%height .and. inp%pointer_x >= node%x + node%width - ui_scrollbar_width()
            if (node%active .or. state%dragging) call scroll_by_bar(inp, state, [node%x + node%width - &
                ui_scrollbar_width(), node%y, ui_scrollbar_width(), node%height], node%height, total, lh)
            if (node%active .and. inp%pointer_pressed .and. .not. on_bar) then
                picked = 1 + floor((inp%pointer_y - node%y - pad + state%scroll) / lh)
                if (picked >= 1 .and. picked <= size(items)) then
                    selected = picked
                    reveal = .true.
                end if
            end if
            if (node%focused) then
                do k = 1, inp%key_count
                    select case(inp%keys(k))
                    case(KEY_ARROW_UP); selected = max(1, selected - 1)
                    case(KEY_ARROW_DOWN); selected = min(size(items), selected + 1)
                    case(KEY_HOME); selected = 1
                    case(KEY_END); selected = size(items)
                    case(KEY_PAGE_UP)
                        selected = max(1, selected - max(1, int(node%height / lh) - 1))
                    case(KEY_PAGE_DOWN)
                        selected = min(size(items), selected + max(1, int(node%height / lh) - 1))
                    case(KEY_ENTER); go = .true.
                    end select
                end do
                reveal = reveal .or. selected /= old
            end if
            go = go .or. input_host_submitted(inp, trim(node%id))
            if (inp%double_click_id == node%id .and. selected == old) go = .true.
            selected = max(0, min(size(items), selected))
            ! A selection the application moved (j and k) also scrolls into view.
            if (selected /= state%caret) reveal = .true.
            state%caret = selected
            if (reveal .and. selected > 0) then
                state%scroll = min(state%scroll, (selected - 1) * lh)
                state%scroll = max(state%scroll, selected * lh + 2 * pad - node%height)
            end if
            node%content_height = size(items) * lh
            state%scroll = max(0.0, min(state%scroll, &
                node%content_height + 2 * pad - node%height))
            node%scroll = state%scroll
        end associate
        node%value = real(selected)
        node%line_count = size(items)
        allocate(node%lines(size(items)))
        ! One allocation for the body: appending item by item is quadratic.
        allocate(character(len=sum(len_trim(items)) + size(items)) :: node%body)
        first = 1
        do k = 1, size(items)
            node%lines(k)%first = first
            node%lines(k)%last = first + len_trim(items(k)) - 1
            node%body(first:node%lines(k)%last + 1) = trim(items(k)) // new_line('a')
            first = node%lines(k)%last + 2
            node%lines(k)%y = (k - 1) * lh
            node%lines(k)%size = node%text_size
            if (present(style)) node%lines(k)%style = style_weight(style)
        end do
        if (present(tones) .or. (present(lead) .and. present(lead_tones)) .or. &
            (present(run_ends) .and. present(run_tones))) &
            call item_runs(node, tones, lead, lead_tones, run_ends, run_tones)
        changed = selected /= old
        if (present(activated)) activated = go .and. selected > 0
        if (changed .or. go) ctx%followup = .true.
        call place_and_emit(ctx, node)
    end function list_box

    subroutine item_runs(node, tones, lead, lead_tones, run_ends, run_tones)
        !! Runs over the body of a list: per item its lead or its runs, then
        !! the rest with its newline.
        type(ui_node_t), intent(inout) :: node
        integer, intent(in), optional :: tones(:), lead(:), lead_tones(:)
        integer, intent(in), optional :: run_ends(:, :), run_tones(:, :)
        integer :: k, m, t, n, j, per
        integer, allocatable :: ends(:), tones_of(:)
        n = node%line_count
        per = 1
        if (present(run_ends) .and. present(run_tones)) per = max(1, size(run_ends, 1))
        allocate(ends((per + 1) * n), tones_of((per + 1) * n))
        m = 0
        do k = 1, n
            t = UI_TONE_NORMAL
            if (present(tones)) then
                if (k <= size(tones)) t = tones(k)
            end if
            if (present(run_ends) .and. present(run_tones)) then
                if (k <= size(run_ends, 2) .and. k <= size(run_tones, 2)) then
                    do j = 1, min(size(run_ends, 1), size(run_tones, 1))
                        if (run_ends(j, k) <= 0) exit
                        m = m + 1
                        ends(m) = min(node%lines(k)%first + run_ends(j, k) - 1, node%lines(k)%last)
                        tones_of(m) = run_tones(j, k)
                    end do
                    m = m + 1
                    ends(m) = node%lines(k)%last + 1
                    tones_of(m) = t
                    cycle
                end if
            end if
            if (present(lead) .and. present(lead_tones)) then
                if (k <= size(lead) .and. k <= size(lead_tones)) then
                    if (lead(k) > 0) then
                        m = m + 1
                        ends(m) = min(node%lines(k)%first + lead(k) - 1, node%lines(k)%last)
                        tones_of(m) = lead_tones(k)
                    end if
                end if
            end if
            m = m + 1
            ends(m) = node%lines(k)%last + 1
            tones_of(m) = t
        end do
        node%run_end = ends(1:m)
        node%run_tone = tones_of(1:m)
    end subroutine item_runs

    logical function button(id, label, key, width, height, enabled, ellipsis, size, &
            look, anchor, emphasis, pressed, tooltip, icon) result(clicked)
        !! Push button; true once when activated (pointer release or Enter/Space).
        !! `size` is the logical text size of the label; `look` and `anchor` as
        !! for `text`; `emphasis` UI_EMPHASIS_NORMAL (default), _PRIMARY or _QUIET.
        !! `pressed` makes it a toggle button shown in that state (a selected
        !! tool); the application changes the state when it is clicked.
        !! `tooltip` names a button whose label is a symbol: hosts show it on
        !! hover and give it to assistive technology as the button's name.
        !! `icon` names a symbol of fortui_icons shown before the label; with an
        !! empty label the button is square and `tooltip` should name it.
        character(*), intent(in) :: id
        character(*), intent(in), optional :: label
        integer, intent(in), optional :: key, emphasis
        real, intent(in), optional :: width, height, size
        logical, intent(in), optional :: enabled, ellipsis, pressed
        character(*), intent(in), optional :: look, anchor, tooltip, icon

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        real :: natural

        clicked = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        node%kind = UI_BUTTON
        if (present(tooltip)) node%tooltip = tooltip
        if (present(emphasis)) node%emphasis = emphasis
        node%id = scoped_id(id, key)
        if (.not. claim(ctx, trim(node%id), "button")) return
        call layout_marks(look, anchor, node%look, node%anchor)
        node%text = trim(id)
        if (present(label)) node%text = label
        node%text_size = label_size()
        if (present(size)) node%text_size = max(1.0, size)
        natural = max(ui_control_min_width(), text_width(trim(node%text), node%text_size, &
            style_weight_label()) + 2.0 * ui_control_padding())
        if (present(icon)) then
            if (icon_known(icon)) then
                node%icon = icon
                node%glyph = icon_glyph(icon)
            end if
        end if
        if (allocated(node%icon)) then
            if (len_trim(node%text) == 0) then
                natural = ui_control_height()
            else
                natural = text_width(trim(node%text), node%text_size, style_weight_label()) + &
                    2.0 * ui_control_padding() + icon_size(node%text_size) + ICON_GAP
            end if
        end if
        node%width = resolve_width(width, natural)
        node%width_mode = width_mode(width)
        node%height = ui_control_height()
        if (present(height)) node%height = max(0.0, height)
        if (present(ellipsis)) node%ellipsis = ellipsis
        if (present(pressed)) then
            node%toggle = .true.
            node%checked = pressed
        end if
        call set_enabled(node, enabled)

        call decorate_from_input(ctx, node)
        if (.not. node%disabled) clicked = input_activated(ctx%input, trim(node%id))
        if (clicked) ctx%followup = .true.
        call place_and_emit(ctx, node)
    end function button

    logical function link(id, label, href, key, width, ellipsis, size, style, tone, &
            look, anchor) result(clicked)
        !! A hyperlink to `href`, a location such as "/docs/intro"; true once when
        !! activated, so the application navigates itself. A host that knows
        !! locations (a browser) shows `href` and opens it on its own when asked to,
        !! for example in a new tab. Laid out like text of `style` and `size`.
        !! `look` and `anchor` as for `text`.
        character(*), intent(in) :: id, label, href
        integer, intent(in), optional :: key, style, tone
        real, intent(in), optional :: width, size
        logical, intent(in), optional :: ellipsis
        character(*), intent(in), optional :: look, anchor

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node

        clicked = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        node%kind = UI_LINK
        node%id = scoped_id(id, key)
        if (.not. claim(ctx, trim(node%id), "link")) return
        call layout_marks(look, anchor, node%look, node%anchor)
        node%text = label
        node%body = href
        node%tone = UI_TONE_LINK
        if (present(tone)) node%tone = tone
        if (present(style)) node%style = style
        node%text_size = style_size(node%style)
        if (present(size)) node%text_size = max(1.0, size)
        node%width = resolve_width(width, &
            text_width(label, node%text_size, style_weight(node%style)))
        node%width_mode = width_mode(width)
        if (present(ellipsis)) node%ellipsis = ellipsis
        if (node%ellipsis .and. .not. present(width)) &
            node%width = min(node%width, layout_fill_width())
        node%height = text_line_height(node%text_size)
        node%focusable = .true.

        call decorate_from_input(ctx, node)
        clicked = input_activated(ctx%input, trim(node%id))
        if (clicked) ctx%followup = .true.
        call place_and_emit(ctx, node)
    end function link

    logical function checkbox(id, checked, label, key, width, enabled) result(toggled)
        !! Checkbox bound to the caller's `checked`; true when toggled this frame.
        character(*), intent(in) :: id
        logical, intent(inout) :: checked
        character(*), intent(in), optional :: label
        integer, intent(in), optional :: key
        real, intent(in), optional :: width
        logical, intent(in), optional :: enabled

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node

        toggled = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        node%kind = UI_CHECKBOX
        node%id = scoped_id(id, key)
        if (.not. claim(ctx, trim(node%id), "checkbox")) return
        if (present(label)) node%text = label
        node%text_size = style_size(UI_BODY_STYLE)
        node%width = resolve_width(width, text_width(trim(node%text), node%text_size) + &
            ui_check_size() + ui_check_gap() + 4.0)
        node%height = ui_control_height()
        call set_enabled(node, enabled)

        if (.not. node%disabled .and. input_activated(ctx%input, trim(node%id))) then
            checked = .not. checked
            toggled = .true.
            ctx%followup = .true.
        end if
        node%checked = checked

        call decorate_from_input(ctx, node)
        call place_and_emit(ctx, node)
    end function checkbox

    logical function slider_real(id, lo, hi, value, step, key, width, enabled, label) &
            result(changed)
        character(*), intent(in) :: id
        real, intent(in) :: lo, hi
        real, intent(inout) :: value
        real, intent(in), optional :: step
        integer, intent(in), optional :: key
        real, intent(in), optional :: width
        logical, intent(in), optional :: enabled
        character(*), intent(in), optional :: label
        real :: s

        s = 0.0
        if (present(step)) s = max(0.0, step)
        changed = slider_core(id, lo, hi, value, s, key, width, enabled, label)
    end function slider_real

    logical function slider_int(id, lo, hi, value, step, key, width, enabled, label) &
            result(changed)
        character(*), intent(in) :: id
        integer, intent(in) :: lo, hi
        integer, intent(inout) :: value
        integer, intent(in), optional :: step
        integer, intent(in), optional :: key
        real, intent(in), optional :: width
        logical, intent(in), optional :: enabled
        character(*), intent(in), optional :: label
        real :: r, s
        integer :: old

        s = 1.0
        if (present(step)) s = real(max(1, step))
        old = value
        r = real(value)
        changed = slider_core(id, real(lo), real(hi), r, s, key, width, enabled, label)
        value = nint(r)
        changed = value /= old
    end function slider_int

    logical function slider_core(id, lo_in, hi_in, value, step, key, width, enabled, label) &
            result(changed)
        !! Drag or arrow keys (when focused) move `value` within [lo, hi] in `step`
        !! increments (step 0: continuous drag, 1% per key press).
        character(*), intent(in) :: id
        real, intent(in) :: lo_in, hi_in, step
        real, intent(inout) :: value
        integer, intent(in), optional :: key
        real, intent(in), optional :: width
        logical, intent(in), optional :: enabled
        character(*), intent(in), optional :: label

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        real :: lo, hi, old_value, fraction, key_step
        integer :: k
        character(len=:), allocatable :: reported

        changed = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        lo = min(lo_in, hi_in)
        hi = max(lo_in, hi_in)
        key_step = step
        if (key_step <= 0.0) key_step = 0.01 * (hi - lo)

        node%kind = UI_SLIDER
        node%id = scoped_id(id, key)
        if (.not. claim(ctx, trim(node%id), "slider")) return
        if (present(label)) node%name = label
        node%width = resolve_width(width, 200.0)
        node%width_mode = width_mode(width)
        node%height = ui_control_height()
        call set_enabled(node, enabled)
        call decorate_from_input(ctx, node)

        old_value = value
        value = max(lo, min(hi, value))
        if (.not. node%disabled .and. input_host_value(ctx%input, trim(node%id), reported)) then
            value = parse_number(reported, value)
            if (step > 0.0) value = lo + real(nint((value - lo) / step)) * step
            value = max(lo, min(hi, value))
        end if
        associate(inp => ctx%input)
            if (.not. node%disabled .and. node%active .and. inp%pointer_down) then
                ! The thumb's centre travels between half its width from both ends.
                fraction = (inp%pointer_x - node%x - 0.5 * theme%slider_thumb) / &
                    max(node%width - theme%slider_thumb, 1.0)
                fraction = max(0.0, min(1.0, fraction))
                value = lo + fraction * (hi - lo)
                if (step > 0.0) value = lo + real(nint((value - lo) / step)) * step
                value = max(lo, min(hi, value))
            end if
            if (.not. node%disabled .and. node%focused) then
                do k = 1, inp%key_count
                    select case (inp%keys(k))
                    case (KEY_ARROW_LEFT, KEY_ARROW_DOWN); value = max(lo, value - key_step)
                    case (KEY_ARROW_RIGHT, KEY_ARROW_UP); value = min(hi, value + key_step)
                    case (KEY_HOME); value = lo
                    case (KEY_END); value = hi
                    end select
                end do
            end if
        end associate

        changed = abs(value - old_value) > epsilon(1.0) * max(1.0, abs(old_value))
        if (changed) ctx%followup = .true.
        node%value = value
        node%min_value = lo
        node%max_value = hi
        call emit_at_current_position(ctx, node)
    end function slider_core

    logical function tabs(id, labels, selected, width, size) result(changed)
        !! Tab bar over `width`, or the remaining row/column width: equal-width
        !! tabs, each at least as wide as its label. When the labels do not fit,
        !! every tab takes its label's width and hosts that can scroll the bar
        !! (the browser) do. `selected` (1-based) changes by click, Enter/Space
        !! or the arrow keys on a focused tab. Returns whether `selected` changed.
        character(*), intent(in) :: id
        character(*), intent(in) :: labels(:)
        integer, intent(inout) :: selected
        real, intent(in), optional :: width, size

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        real :: total, w, tsize
        real, allocatable :: natural(:)
        logical :: overflow
        integer :: k, n, old, j

        changed = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        n = ubound(labels, 1) ! `size` is the text size argument here
        if (n == 0) return
        old = selected
        selected = max(1, min(n, selected))
        total = layout_fill_width()
        if (present(width)) total = max(0.0, width)
        tsize = label_size()
        if (present(size)) tsize = max(1.0, size)
        allocate (natural(n))
        do k = 1, n
            natural(k) = text_width(trim(labels(k)), tsize) + 2.0 * TAB_PADDING
        end do
        overflow = sum(max(natural, total / real(n))) > total + 0.5

        ! A row of its own, so hosts that lay out themselves keep the tabs together.
        call row_begin(0.0, look="fui-tabs")
        do k = 1, n
            node = ui_node_t()
            node%kind = UI_TAB
            node%id = scoped_id(id, k)
            if (.not. claim(ctx, trim(node%id), "tabs")) cycle
            node%text = trim(labels(k))
            node%text_size = tsize
            w = max(natural(k), total / real(n))
            if (overflow) w = natural(k)
            call layout_place(ui_tab_height(), node%x, node%y)
            node%width = w
            ! Without a width the tabs share their container (the host may resize it).
            node%width_mode = WIDTH_FILL
            if (present(width) .or. overflow) node%width_mode = WIDTH_FIXED
            node%height = ui_tab_height()
            node%focusable = .true.
            node%hovered = pointed_at(ctx, node)
            node%focused = input_focused(ctx%input, trim(node%id))
            node%active = input_active(ctx%input, trim(node%id))
            if (input_activated(ctx%input, trim(node%id))) selected = k
            if (node%focused) then
                do j = 1, ctx%input%key_count
                    select case (ctx%input%keys(j))
                    case (KEY_ARROW_LEFT); selected = max(1, k - 1)
                    case (KEY_ARROW_RIGHT); selected = min(n, k + 1)
                    case (KEY_HOME); selected = 1
                    case (KEY_END); selected = n
                    case default; cycle
                    end select
                    ! The focus goes with the selection, as in every tab bar.
                    ctx%focus_request = scoped_id(id, selected)
                    ctx%focus_name = ""
                end do
            end if
            call layout_node_view(node%clip, node%layer)
            node%box = layout_note_node()
            j = ctx%current_frame%append(node)
            call layout_advance(w, ui_tab_height())
        end do
        call row_end()
        do k = 1, n
            j = ctx%current_frame%find(scoped_id(id, k))
            if (j > 0) ctx%current_frame%nodes(j)%checked = k == selected
        end do
        changed = selected /= old
        if (changed) ctx%followup = .true.
    end function tabs

    ! --- canvas -----------------------------------------------------------------------

    subroutine canvas_begin(id, view_state, events, width, height, fill, keyboard, shortcuts)
        !! Declare a custom-graphics canvas. Size defaults to the remaining space of
        !! the current container. Pointer events are reported in canvas coordinates;
        !! a click or double click schedules a follow-up frame.
        character(*), intent(in) :: id
        type(canvas_view_t), intent(in) :: view_state
        type(canvas_events_t), intent(out), optional :: events
        type(canvas_events_t) :: ev
        real, intent(in), optional :: width, height
        integer(int32), intent(in), optional :: fill
        !! Takes every key while it has the focus, Tab included (canvas_keys).
        logical, intent(in), optional :: keyboard
        !! With `keyboard`, leaves chords with Ctrl or Meta to the application's
        !! shortcuts (ui_shortcut), as a text editor does; without, it keeps
        !! them, as a terminal does.
        logical, intent(in), optional :: shortcuts

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        character(len=:), allocatable :: full
        real :: aw, ah, wx, wy
        integer :: st
        logical :: active, tapped

        ev = canvas_events_t()
        if (present(events)) events = ev
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        if (ctx%canvas_node /= 0) then
            call report_error("fortui_widgets", "canvas_begin", "nested canvas_begin")
            return
        end if

        full = scoped_id(id)
        if (.not. claim(ctx, full, "canvas_begin")) return
        node%kind = UI_CANVAS
        node%id = full
        node%focusable = .true.
        if (present(keyboard)) node%keyboard = keyboard
        if (present(shortcuts)) node%shortcuts = shortcuts
        node%canvas_view = view_state
        if (present(fill)) node%fill = fill
        call layout_get_cursor(node%x, node%y)
        call layout_available(aw, ah)
        node%width = aw
        node%height = ah
        ! UI_FILL (or any negative size) keeps the remaining space.
        if (present(width)) then
            if (width >= 0.0) node%width = max(1.0, width)
        end if
        if (present(height)) then
            if (height >= 0.0) node%height = max(1.0, height)
        end if
        call decorate_from_input(ctx, node)

        st = ctx%state(full)
        associate(inp => ctx%input, s => ctx%states(st))
            active = input_active(inp, full)
            ev%width = node%width
            ev%height = node%height
            ev%hovered = node%hovered
            ev%pointer_slop = inp%pointer_slop
            ev%local_x = inp%pointer_x - node%x
            ev%local_y = inp%pointer_y - node%y
            call canvas_to_world(view_state, ev%local_x, ev%local_y, &
                ev%x, ev%y)
            call canvas_to_world(view_state, inp%press_x - node%x, inp%press_y - node%y, &
                wx, wy)
            ev%press_x = wx
            ev%press_y = wy
            ! A press released before this frame was routed (a quick tap in a
            ! slow frame) left this canvas activated instead of active.
            tapped = inp%pointer_pressed .and. inp%pointer_released .and. &
                trim(inp%activated_id) == full
            ev%pressed = inp%pointer_pressed .and. (active .or. tapped)
            ev%captured = active .and. inp%pointer_down
            ev%dragging = ev%captured .and. inp%drag_exceeded
            ev%drag_started = ev%dragging .and. .not. s%dragging
            ev%released = inp%pointer_released .and. (s%captured .or. tapped)
            ev%drag_ended = s%dragging .and. .not. ev%dragging
            if (ev%captured) then
                ev%drag_dx = inp%pointer_dx
                ev%drag_dy = inp%pointer_dy
            end if
            ev%clicked = len_trim(inp%click_id) > 0 .and. trim(inp%click_id) == full
            ev%double_clicked = len_trim(inp%double_click_id) > 0 .and. &
                trim(inp%double_click_id) == full
            ev%wheel = input_wheel_for(inp, full)
            ev%wheel_x = input_wheel_x_for(inp, full)
            ev%mods = inp%mods_down
            ev%middle_pressed = inp%middle_pressed .and. node%hovered
            ev%middle_released = inp%middle_released .and. node%hovered
            ev%secondary_pressed = inp%secondary_pressed .and. node%hovered
            if (node%hovered) then
                ev%drag_over = inp%drag_over
                ev%dropped = inp%dropped
                if (ev%dropped > 0) ev%drop_text = inp%drop_text
            end if
            ev%focused = node%focused
            ev%kind = inp%pointer_kind
            ev%pressure = inp%pressure
            ev%tilt_x = inp%tilt_x
            ev%tilt_y = inp%tilt_y
            ! The primary pointer's positions since the last frame, in canvas
            ! coordinates, while it is over or captured by this canvas.
            if ((ev%captured .or. ev%pressed .or. ev%released .or. node%hovered) .and. &
                inp%sample_count > 0) then
                allocate (ev%samples(4, inp%sample_count))
                ev%samples = inp%samples(:, 1:inp%sample_count)
                ev%samples(1, :) = ev%samples(1, :) - node%x
                ev%samples(2, :) = ev%samples(2, :) - node%y
            else
                allocate (ev%samples(4, 0))
            end if
            ev%touches = inp%touch_count
            if ((inp%gesture .or. inp%pinch /= 1.0) .and. inp%gesture_x >= node%x .and. &
                inp%gesture_x <= node%x + node%width .and. &
                inp%gesture_y >= node%y .and. inp%gesture_y <= node%y + node%height) then
                ev%pinch = inp%pinch
                ev%pan_dx = inp%pan_dx
                ev%pan_dy = inp%pan_dy
                ev%gesture_x = inp%gesture_x - node%x
                ev%gesture_y = inp%gesture_y - node%y
            end if
            s%dragging = ev%dragging
            s%captured = ev%captured
        end associate
        if (ev%clicked .or. ev%double_clicked) ctx%followup = .true.

        node%layer_first = ctx%current_frame%layer_count + 1
        node%label_first = ctx%current_frame%label_count + 1
        node%run_first = ctx%current_frame%run_count + 1
        node%rect_first = ctx%current_frame%rect_count + 1
        node%path_first = ctx%current_frame%path_count + 1
        call layout_node_view(node%clip, node%layer)
        node%box = layout_note_node()
        ctx%canvas_node = ctx%current_frame%append(node)
        call layout_advance(node%width, node%height)
        if (present(events)) events = ev
    end subroutine canvas_begin

    subroutine canvas_end(view_state)
        !! Close the canvas; an updated view (e.g. after wheel zoom) is recorded.
        type(canvas_view_t), intent(in), optional :: view_state
        type(fortui_context_t), pointer :: ctx

        ctx => get_default_context()
        if (.not. composing(ctx)) return
        if (ctx%canvas_node == 0) then
            call report_error("fortui_widgets", "canvas_end", &
                "canvas_end without canvas_begin")
            return
        end if
        if (present(view_state)) ctx%current_frame%nodes(ctx%canvas_node)%canvas_view = &
            view_state
        ctx%canvas_node = 0
    end subroutine canvas_end

    logical function canvas_ready(ctx, proc)
        type(fortui_context_t), pointer, intent(in) :: ctx
        character(*), intent(in) :: proc

        canvas_ready = .false.
        if (.not. composing(ctx)) return
        if (ctx%canvas_node == 0) then
            call report_error("fortui_widgets", proc, &
                "called outside canvas_begin/canvas_end")
            return
        end if
        canvas_ready = .true.
    end function canvas_ready

    function layer_key(ctx, key) result(full)
        type(fortui_context_t), intent(in) :: ctx
        character(*), intent(in) :: key
        character(len=:), allocatable :: full
        full = trim(ctx%current_frame%nodes(ctx%canvas_node)%id) // "/" // trim(key)
    end function layer_key

    subroutine canvas_vertices(key, generation, xy)
        !! Shared vertex layer: world positions xy(2,n), copied only when
        !! `generation` changes. Point and line layers reference it by `key`.
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        real, intent(in) :: xy(:, :)

        type(fortui_context_t), pointer :: ctx
        integer :: slot

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_vertices")) return
        slot = ctx%canvas%submit_vertices(layer_key(ctx, key), generation, xy, &
            ctx%frame_count)
    end subroutine canvas_vertices

    integer function vertex_slot(ctx, vertices, proc) result(slot)
        !! Slot of the vertex layer `vertices` submitted earlier in this frame.
        type(fortui_context_t), intent(in) :: ctx
        character(*), intent(in) :: vertices, proc

        slot = ctx%canvas%lookup(layer_key(ctx, vertices))
        if (slot > 0) then
            if (ctx%canvas%layers(slot)%kind /= LAYER_VERTICES .or. &
                ctx%canvas%layers(slot)%last_frame /= ctx%frame_count) slot = 0
        end if
        if (slot == 0) call report_error("fortui_widgets", proc, "vertex layer '" // &
            trim(vertices) // "' was not declared by canvas_vertices in this canvas")
    end function vertex_slot

    subroutine canvas_points_own(key, generation, xy, rgba, sizes, size, world_size, &
            min_pixels)
        !! Retained point-sprite layer with its own positions xy(2,n); data is copied
        !! only when `generation` changes. rgba(n) or rgba(1) packed colours
        !! (ui_rgba); sizes(n) diameters or uniform `size`; world_size scales sizes
        !! with zoom; min_pixels is the smallest drawn diameter.
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        real, intent(in) :: xy(:, :)
        integer(int32), intent(in) :: rgba(:)
        real, intent(in), optional :: sizes(:)
        real, intent(in), optional :: size
        logical, intent(in), optional :: world_size
        real, intent(in), optional :: min_pixels

        type(fortui_context_t), pointer :: ctx
        integer :: vslot, slot

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_points")) return
        vslot = ctx%canvas%submit_vertices(layer_key(ctx, key) // "@xy", generation, xy, &
            ctx%frame_count)
        if (vslot == 0) return
        slot = ctx%canvas%submit_points(layer_key(ctx, key), vslot, generation, rgba, &
            sizes, size, ctx%frame_count)
        call finish_points(ctx, slot, world_size, min_pixels)
    end subroutine canvas_points_own

    subroutine canvas_points_shared(key, vertices, rgba, sizes, size, world_size, &
            min_pixels, generation)
        !! Point layer drawing the shared vertex layer `vertices`. Colours/sizes are
        !! copied when `generation` (default: the vertex generation) or the vertex
        !! count changes.
        character(*), intent(in) :: key, vertices
        integer(int32), intent(in) :: rgba(:)
        real, intent(in), optional :: sizes(:)
        real, intent(in), optional :: size
        logical, intent(in), optional :: world_size
        real, intent(in), optional :: min_pixels
        integer, intent(in), optional :: generation

        type(fortui_context_t), pointer :: ctx
        integer :: vslot, slot, gen

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_points")) return
        vslot = vertex_slot(ctx, vertices, "canvas_points")
        if (vslot == 0) return
        gen = ctx%canvas%layers(vslot)%generation
        if (present(generation)) gen = generation
        slot = ctx%canvas%submit_points(layer_key(ctx, key), vslot, gen, rgba, sizes, &
            size, ctx%frame_count)
        call finish_points(ctx, slot, world_size, min_pixels)
    end subroutine canvas_points_shared

    subroutine finish_points(ctx, slot, world_size, min_pixels)
        type(fortui_context_t), intent(inout) :: ctx
        integer, intent(in) :: slot
        logical, intent(in), optional :: world_size
        real, intent(in), optional :: min_pixels

        if (slot == 0) return
        associate(l => ctx%canvas%layers(slot))
            l%world_size = .true.
            if (present(world_size)) l%world_size = world_size
            l%min_pixels = 1.0
            if (present(min_pixels)) l%min_pixels = max(0.0, min_pixels)
        end associate
        call add_layer_ref(ctx, slot)
    end subroutine finish_points

    subroutine canvas_lines_own(key, generation, xy, rgba, segments, segment_generation, &
            width)
        !! Retained indexed line layer with its own vertices xy(2,nv), per-vertex
        !! colours rgba(nv) (or rgba(1)) and 1-based vertex pairs segments(2,ns).
        !! Vertices/colours are copied when `generation` changes; segments when
        !! `segment_generation` (default: generation) or the vertex count changes.
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        real, intent(in) :: xy(:, :)
        integer(int32), intent(in) :: rgba(:)
        integer, intent(in) :: segments(:, :)
        integer, intent(in), optional :: segment_generation
        real, intent(in), optional :: width

        type(fortui_context_t), pointer :: ctx
        integer :: vslot, slot, sgen

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_lines")) return
        sgen = generation
        if (present(segment_generation)) sgen = segment_generation
        vslot = ctx%canvas%submit_vertices(layer_key(ctx, key) // "@xy", generation, xy, &
            ctx%frame_count)
        if (vslot == 0) return
        slot = ctx%canvas%submit_lines(layer_key(ctx, key), vslot, generation, rgba, sgen, &
            segments, ctx%frame_count)
        call finish_lines(ctx, slot, width)
    end subroutine canvas_lines_own

    subroutine canvas_lines_shared(key, vertices, segments, rgba, generation, width)
        !! Line layer over the shared vertex layer `vertices`: 1-based vertex pairs
        !! segments(2,ns) and per-vertex colours rgba(n) or rgba(1). Both are copied
        !! when `generation` (default: the vertex generation) or the vertex count
        !! changes; segments outside the vertex range are dropped and reported.
        character(*), intent(in) :: key, vertices
        integer, intent(in) :: segments(:, :)
        integer(int32), intent(in) :: rgba(:)
        integer, intent(in), optional :: generation
        real, intent(in), optional :: width

        type(fortui_context_t), pointer :: ctx
        integer :: vslot, slot, gen

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_lines")) return
        vslot = vertex_slot(ctx, vertices, "canvas_lines")
        if (vslot == 0) return
        gen = ctx%canvas%layers(vslot)%generation
        if (present(generation)) gen = generation
        slot = ctx%canvas%submit_lines(layer_key(ctx, key), vslot, gen, rgba, gen, &
            segments, ctx%frame_count)
        call finish_lines(ctx, slot, width)
    end subroutine canvas_lines_shared

    subroutine finish_lines(ctx, slot, width)
        type(fortui_context_t), intent(inout) :: ctx
        integer, intent(in) :: slot
        real, intent(in), optional :: width

        if (slot == 0) return
        ctx%canvas%layers(slot)%line_width = 1.0
        if (present(width)) ctx%canvas%layers(slot)%line_width = max(1.0, width)
        call add_layer_ref(ctx, slot)
    end subroutine finish_lines

    subroutine add_layer_ref(ctx, slot)
        type(fortui_context_t), intent(inout) :: ctx
        integer, intent(in) :: slot
        integer :: ignored

        ignored = ctx%current_frame%append_layer(ctx%canvas%ref(slot))
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%layer_count = node%layer_count + 1
        end associate
    end subroutine add_layer_ref

    subroutine canvas_image(key, generation, rgba, x, y, width, height)
        !! Retained image drawn into the world rectangle (x, y, width, height):
        !! pixels rgba(columns, rows) packed with ui_rgba, row 1 at the top. The
        !! pixels are copied only when `generation` or the image size changes.
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        integer(int32), intent(in) :: rgba(:, :)
        real, intent(in) :: x, y, width, height

        type(fortui_context_t), pointer :: ctx
        integer :: slot

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_image")) return
        slot = ctx%canvas%submit_image(layer_key(ctx, key), generation, rgba, &
            [x, y, width, height], ctx%frame_count)
        if (slot > 0) call add_layer_ref(ctx, slot)
    end subroutine canvas_image

    subroutine canvas_image_lent(key, generation, rgba, areas, x, y, width, height, opaque)
        !! canvas_image without a copy, for large pictures that change often.
        !! The caller keeps `rgba` as it is until the frame is painted, and
        !! declares it in each frame. With a new `generation` only `areas`
        !! (x, y from 0, width, height in pixels) differ from the last one.
        !! opaque: nobody has to look whether its pixels hide what is below.
        character(*), intent(in) :: key
        integer, intent(in) :: generation, areas(:, :)
        logical, intent(in), optional :: opaque
        integer(int32), intent(in), contiguous, target :: rgba(:, :)
        real, intent(in) :: x, y, width, height
        type(fortui_context_t), pointer :: ctx
        integer :: slot
        logical :: is_opaque

        is_opaque = .false.
        if (present(opaque)) is_opaque = opaque
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_image_lent")) return
        slot = ctx%canvas%submit_lent(layer_key(ctx, key), generation, rgba, areas, &
            [x, y, width, height], ctx%frame_count, is_opaque)
        if (slot > 0) call add_layer_ref(ctx, slot)
    end subroutine canvas_image_lent

    subroutine canvas_texture(key, generation, rgba)
        !! A retained image that is not drawn by itself, for canvas_sprites:
        !! pixels rgba(columns, rows) packed with ui_rgba, row 1 at the top,
        !! copied only when `generation` or the size changes. Declare it in
        !! every frame that draws its sprites.
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        integer(int32), intent(in) :: rgba(:, :)
        type(fortui_context_t), pointer :: ctx
        integer :: slot

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_texture")) return
        slot = ctx%canvas%submit_image(layer_key(ctx, key), generation, rgba, [0.0, 0.0, 0.0, 0.0], &
            ctx%frame_count)
    end subroutine canvas_texture

    subroutine canvas_sprites(key, texture, corners, uv, alpha, generation)
        !! Quads cut from the canvas_texture `texture`: corners(2, 4, n) in
        !! world units, clockwise from the top left, show the texture between
        !! uv(2, 4, n) (0 to 1, from its top left), each with opacity alpha(n)
        !! (default opaque). Moving, turning or scaling them uploads only the
        !! corners, never the texture; GPUs draw each as two triangles.
        !! `generation` (default: always) says when the quads changed.
        character(*), intent(in) :: key, texture
        real, intent(in) :: corners(:, :, :), uv(:, :, :)
        real, intent(in), optional :: alpha(:)
        integer, intent(in), optional :: generation
        type(fortui_context_t), pointer :: ctx
        integer :: slot, tex, gen

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_sprites")) return
        tex = ctx%canvas%lookup(layer_key(ctx, texture))
        if (tex > 0) then
            if (ctx%canvas%layers(tex)%kind /= LAYER_IMAGE .or. &
                ctx%canvas%layers(tex)%last_frame /= ctx%frame_count) tex = 0
        end if
        if (tex == 0) then
            call report_error("fortui_widgets", "canvas_sprites", "texture '" // trim(texture) // &
                "' was not declared by canvas_texture in this canvas")
            return
        end if
        gen = -1
        if (present(generation)) gen = generation
        if (present(alpha)) then
            slot = ctx%canvas%submit_sprites(layer_key(ctx, key), tex, gen, corners, uv, alpha, ctx%frame_count)
        else
            slot = ctx%canvas%submit_sprites(layer_key(ctx, key), tex, gen, corners, uv, [1.0], ctx%frame_count)
        end if
        if (slot > 0) call add_layer_ref(ctx, slot)
    end subroutine canvas_sprites

    subroutine canvas_mesh(key, generation, xyz, rgba, tris, camera, flat)
        !! Retained filled surface: triangles tris(3, :) (0-based numbers of
        !! vertices xyz(3, :) with colours rgba(:)), seen through `camera`
        !! (fortui_mesh) over the whole canvas, nearer triangles in front. The
        !! geometry is copied only when `generation` or a size changes; moving
        !! the camera copies nothing. Browsers draw it on the GPU. Surfaces are
        !! shaded smooth; `flat` shades every face by its own normal (edges of
        !! solids).
        character(*), intent(in) :: key
        integer, intent(in) :: generation
        real, intent(in) :: xyz(:, :)
        integer(int32), intent(in) :: rgba(:), tris(:, :)
        type(canvas_camera_t), intent(in) :: camera
        logical, intent(in), optional :: flat
        type(fortui_context_t), pointer :: ctx
        integer :: slot
        logical :: faces

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_mesh")) return
        faces = .false.
        if (present(flat)) faces = flat
        slot = ctx%canvas%submit_mesh(layer_key(ctx, key), generation, xyz, rgba, tris, &
            reshape(camera%m, [16]), camera%light, ctx%frame_count, faces)
        if (slot > 0) call add_layer_ref(ctx, slot)
    end subroutine canvas_mesh

    subroutine canvas_keys(presses, n)
        !! This frame's key presses for the open canvas when it has the focus and
        !! was begun with `keyboard`, in the order they happened: typed
        !! characters (KEY_NONE with their code point) and named keys, with
        !! modifiers. Presses an application shortcut asked for are left out.
        type(key_press_t), allocatable, intent(out) :: presses(:)
        integer, intent(out) :: n
        type(fortui_context_t), pointer :: ctx
        integer :: i

        n = 0
        allocate(presses(0))
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_keys")) return
        associate(node => ctx%current_frame%nodes(ctx%canvas_node), inp => ctx%input)
            if (.not. (node%keyboard .and. node%focused)) return
            deallocate(presses)
            allocate(presses(max(1, inp%press_shown)))
            do i = 1, inp%press_shown
                if (inp%presses(i)%wanted .and. .not. inp%presses(i)%consumed) cycle
                n = n + 1
                presses(n) = inp%presses(i)
            end do
        end associate
    end subroutine canvas_keys

    subroutine canvas_cells(key, generation, cols, rows, cp, fg, bg, attr, x, y, width, &
            height, size, extend_edges)
        !! Retained grid of cols x rows character cells drawn into the world
        !! rectangle (x, y, width, height) with the monospace face at logical
        !! `size`: code points, foreground and background colours (ui_rgba) and
        !! CELL_* attributes, row by row from the top. A terminal draws one cell
        !! per character cell; pixel hosts draw each glyph into its cell.
        character(*), intent(in) :: key
        integer, intent(in) :: generation, cols, rows
        integer(int32), intent(in) :: cp(:), fg(:), bg(:), attr(:)
        real, intent(in) :: x, y, width, height, size
        !! The backgrounds of the last column reach the canvas's right edge, so a
        !! full-width bar leaves no strip of another colour; below the last row
        !! the canvas fill shows.
        logical, intent(in), optional :: extend_edges

        type(fortui_context_t), pointer :: ctx
        integer :: slot
        logical :: extend

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_cells")) return
        extend = .false.
        if (present(extend_edges)) extend = extend_edges
        slot = ctx%canvas%submit_cells(layer_key(ctx, key), generation, cols, rows, cp, fg, &
            bg, attr, [x, y, width, height], size, ctx%frame_count, extend)
        if (slot > 0) call add_layer_ref(ctx, slot)
    end subroutine canvas_cells

    subroutine ui_set_cell_font(family)
        !! The fontconfig family that character cell grids use instead of the
        !! theme's monospace face ("" returns to the theme's), drawn at the
        !! requested size without snapping to a pixel grid, as terminals do.
        character(*), intent(in) :: family
        cell_font_family = family
    end subroutine ui_set_cell_font

    subroutine ui_cell_metrics(size, cell_width, cell_height)
        !! Logical size of one character cell of the monospace face at `size`
        !! (one terminal cell on a terminal host).
        real, intent(in) :: size
        real, intent(out) :: cell_width, cell_height
        call text_cell_size(size, cell_width, cell_height)
    end subroutine ui_cell_metrics

    subroutine canvas_run(x, y, text, size, family, rgba, bold, italic, underline, strike, anchor, kern, &
        scale, glyph, turn)
        !! Text whose baseline starts at world point (x, y), `size` in world
        !! units (it scales with the zoom), in `family` (any installed family;
        !! Office families fall back to metric-compatible ones, and an empty
        !! name stands for the text or, with `bold`, the title of the theme,
        !! drawn as a label is). Measure it
        !! with ui_text_advance (with the same `kern`, times `scale`, the width
        !! of the characters); `anchor` is returned by nothing and kept for the
        !! application's hit tests. With `glyph` that glyph of the family's
        !! font is drawn, standing for `text`. `turn` turns it clockwise about
        !! (x, y) by that many degrees (90 a quarter, 270 a quarter back).
        real, intent(in) :: x, y, size
        character(*), intent(in) :: text, family
        integer(int32), intent(in), optional :: rgba
        logical, intent(in), optional :: bold, italic, underline, strike
        integer(int64), intent(in), optional :: anchor
        logical, intent(in), optional :: kern
        real, intent(in), optional :: scale
        integer, intent(in), optional :: glyph, turn
        type(fortui_context_t), pointer :: ctx
        type(ui_run_t) :: run
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_run")) return
        run%x = x
        run%y = y
        run%size = size
        run%text = text
        run%family = family
        if (present(rgba)) run%rgba = rgba
        if (present(bold)) run%bold = bold
        if (present(italic)) run%italic = italic
        if (present(underline)) run%underline = underline
        if (present(strike)) run%strike = strike
        if (present(anchor)) run%anchor = anchor
        if (present(kern)) run%kern = kern
        if (present(scale)) run%scale = scale
        if (present(glyph)) run%glyph = glyph
        if (present(turn)) run%turn = modulo(turn, 360)
        call ctx%current_frame%append_run(run)
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%run_count = node%run_count + 1
        end associate
    end subroutine canvas_run

    subroutine canvas_rect(x, y, width, height, rgba)
        !! A filled rectangle in world coordinates, drawn in order with the
        !! canvas's other parts (backgrounds, shading, rules).
        real, intent(in) :: x, y, width, height
        integer(int32), intent(in) :: rgba
        type(fortui_context_t), pointer :: ctx
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_rect")) return
        call ctx%current_frame%append_rect(ui_rect_t(x=x, y=y, w=width, h=height, rgba=rgba))
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%rect_count = node%rect_count + 1
        end associate
    end subroutine canvas_rect

    subroutine canvas_clip(x, y, width, height)
        !! Limits what the canvas draws next, until canvas_unclip, to the
        !! world rectangle (x, y, width, height), within the canvas.
        real, intent(in) :: x, y, width, height
        type(fortui_context_t), pointer :: ctx
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_clip")) return
        call ctx%current_frame%append_rect(ui_rect_t(x=x, y=y, w=width, h=height, rgba=0, clip=1))
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%rect_count = node%rect_count + 1
        end associate
    end subroutine canvas_clip

    subroutine canvas_unclip()
        !! Lifts canvas_clip's limit: what follows is drawn on all the canvas.
        type(fortui_context_t), pointer :: ctx
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_unclip")) return
        call ctx%current_frame%append_rect(ui_rect_t(rgba=0, clip=2))
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%rect_count = node%rect_count + 1
        end associate
    end subroutine canvas_unclip

    subroutine canvas_path(xy, fill, stroke, width, closed)
        !! A polygon (closed, the default) or polyline through the points
        !! xy(:, k) in world coordinates, filled by the even-odd rule and
        !! stroked `width` world units wide; an alpha of 0 leaves the fill or
        !! the stroke out. Drawn in order with the canvas's other parts.
        real, intent(in) :: xy(:, :)
        integer(int32), intent(in) :: fill, stroke
        real, intent(in), optional :: width
        logical, intent(in), optional :: closed
        type(fortui_context_t), pointer :: ctx
        real :: w
        logical :: shut
        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_path")) return
        if (size(xy, 2) < 2) return
        w = 1.0
        if (present(width)) w = width
        shut = .true.
        if (present(closed)) shut = closed
        call ctx%current_frame%append_path(xy, shut, fill, stroke, w)
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%path_count = node%path_count + 1
        end associate
    end subroutine canvas_path

    subroutine canvas_label(x, y, value, size, rgba)
        !! Text label centred horizontally below world point (x, y), at a fixed
        !! logical size. Intended for a bounded set (e.g. the top-N visible labels).
        real, intent(in) :: x, y
        character(*), intent(in) :: value
        real, intent(in), optional :: size
        integer(int32), intent(in), optional :: rgba

        type(fortui_context_t), pointer :: ctx
        type(ui_label_t) :: label
        integer :: ignored

        ctx => get_default_context()
        if (.not. canvas_ready(ctx, "canvas_label")) return
        label%x = x
        label%y = y
        label%text = value
        if (present(size)) label%size = max(1.0, size)
        if (present(rgba)) label%rgba = rgba
        ignored = ctx%current_frame%append_label(label)
        associate(node => ctx%current_frame%nodes(ctx%canvas_node))
            node%label_count = node%label_count + 1
        end associate
    end subroutine canvas_label

    ! --- text views -----------------------------------------------------------------------

    subroutine scroll_text(id, value, size, markdown, width, height, scroll_to)
        !! Scrollable, word-wrapped multi-line UTF-8 text (wheel, scrollbar drag,
        !! arrow/page keys when focused). Size defaults to the remaining space.
        !! The scroll offset is UI-local; it resets to the top when `value` changes.
        character(*), intent(in) :: id
        character(*), intent(in) :: value
        real, intent(in), optional :: size
        logical, intent(in), optional :: markdown
        real, intent(in), optional :: width, height
        real, intent(in), optional :: scroll_to

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        real :: aw, ah, wrap_width, line_h, max_scroll
        integer :: st, k
        logical :: md, active, text_changed

        ctx => get_default_context()
        if (.not. composing(ctx)) return

        node%kind = UI_SCROLL_TEXT
        node%id = scoped_id(id)
        if (.not. claim(ctx, trim(node%id), "scroll_text")) return
        node%focusable = .true.
        node%text_size = style_size(UI_BODY_STYLE)
        if (present(size)) node%text_size = max(4.0, size)
        md = .false.
        if (present(markdown)) md = markdown
        call layout_get_cursor(node%x, node%y)
        call layout_available(aw, ah)
        node%width = aw
        node%height = ah
        if (present(width)) node%width = resolve_width(width, aw)
        node%width_mode = width_mode(width)
        if (present(height)) node%height = max(1.0, height)
        call decorate_from_input(ctx, node)

        st = ctx%state(trim(node%id))
        associate(s => ctx%states(st), inp => ctx%input)
            wrap_width = max(1.0, node%width - 2.0 * ui_scroll_padding() - ui_scrollbar_width())
            text_changed = .not. allocated(s%cache_text)
            if (.not. text_changed) text_changed = len(s%cache_text) /= len(value)
            if (.not. text_changed) text_changed = s%cache_text /= value
            if (text_changed .or. abs(s%cache_width - wrap_width) > 1.0e-3 .or. &
                abs(s%cache_size - node%text_size) > 1.0e-3 .or. &
                (s%cache_markdown .neqv. md)) then
                call text_wrap(value, wrap_width, node%text_size, md, s%cache_lines, &
                    s%cache_count, s%cache_height)
                s%cache_width = wrap_width
                s%cache_size = node%text_size
                s%cache_markdown = md
                s%wraps = s%wraps + 1
                if (text_changed) then
                    s%cache_text = value
                    s%scroll = 0.0
                end if
            end if

            line_h = text_line_height(node%text_size)
            s%scroll = s%scroll - input_wheel_for(inp, trim(node%id)) * 3.0 * line_h
            if (node%active .or. s%dragging) call scroll_by_bar(inp, s, [node%x + node%width - &
                ui_scrollbar_width(), node%y, ui_scrollbar_width(), node%height], node%height, &
                s%cache_height + 2.0 * ui_scroll_padding(), line_h)
            if (node%focused) then
                do k = 1, inp%key_count
                    select case (inp%keys(k))
                    case (KEY_ARROW_UP); s%scroll = s%scroll - line_h
                    case (KEY_ARROW_DOWN); s%scroll = s%scroll + line_h
                    case (KEY_PAGE_UP); s%scroll = s%scroll - node%height
                    case (KEY_PAGE_DOWN); s%scroll = s%scroll + node%height
                    case (KEY_HOME); s%scroll = 0.0
                    case (KEY_END); s%scroll = huge(1.0)
                    end select
                end do
            end if
            if (present(scroll_to)) s%scroll = scroll_to
            max_scroll = max(0.0, s%cache_height + 2.0 * ui_scroll_padding() - node%height)
            s%scroll = max(0.0, min(max_scroll, s%scroll))

            node%body = value
            node%lines = s%cache_lines(1:s%cache_count)
            node%line_count = s%cache_count
            node%content_height = s%cache_height
            node%scroll = s%scroll
            node%markdown = md
        end associate
        call emit_at_current_position(ctx, node)
    end subroutine scroll_text

    logical function text_input(id, value, placeholder, submitted, width, enabled, key, &
            size, lines, secret, label) &
            result(changed)
        !! UTF-8 text field. Focus by click or Tab; typing inserts at the caret;
        !! Backspace/Delete/Left/Right/Home/End edit; Enter sets `submitted`;
        !! Escape leaves the field. Shift with these keys or a drag selects,
        !! mod+a selects all, mod+c, mod+x and mod+v copy, cut and paste. A
        !! field of one line that gets the focus without a click is selected
        !! as a whole, so that typing replaces it. Each edit commits to `value` (no draft session).
        !! Returns whether `value` changed in this frame. Width defaults to the
        !! remaining width of the current container.
        !!
        !! With `lines` above 1 the field shows that many lines and holds text of
        !! any number of lines: Enter starts a new line and never submits, Up and
        !! Down move between lines, and Home and End act on the caret's line.
        !!
        !! Ctrl (Option on macOS) with Left and Right moves by words, with
        !! Backspace and Delete it removes one, and a double click selects one.
        !! A text larger than the field scrolls with the caret, one of several
        !! lines also with the wheel.
        !!
        !! `secret` is for keys and passwords in one line: every host shows
        !! bullets, and the text cannot be copied out of the field. `label`
        !! names the field for assistive technology, which does not know a text
        !! drawn beside it.
        character(*), intent(in) :: id
        character(len=:), allocatable, intent(inout) :: value
        character(*), intent(in), optional :: placeholder
        logical, intent(out), optional :: submitted
        real, intent(in), optional :: width, size
        logical, intent(in), optional :: enabled, secret
        integer, intent(in), optional :: key, lines
        character(*), intent(in), optional :: label

        type(fortui_context_t), pointer :: ctx
        type(ui_node_t) :: node
        character(len=:), allocatable :: old, typed
        integer :: st, k, c, m, i, done, press, keys_done, old_caret
        logical :: did_submit, area

        changed = .false.
        did_submit = .false.
        if (present(submitted)) submitted = .false.
        if (.not. allocated(value)) value = ""
        ctx => get_default_context()
        if (.not. composing(ctx)) return

        area = .false.
        if (present(lines)) area = lines > 1
        node%kind = UI_TEXT_INPUT
        if (area) node%kind = UI_TEXT_AREA
        node%id = scoped_id(id, key)
        if (.not. claim(ctx, trim(node%id), "text_input")) return
        call set_enabled(node, enabled)
        if (present(placeholder)) node%text = placeholder
        if (present(secret)) node%secret = secret .and. .not. area
        if (present(label)) node%name = label
        node%width = max(40.0, resolve_width(width, layout_fill_width()))
        node%width_mode = WIDTH_FILL
        if (present(width)) node%width_mode = width_mode(width)
        node%height = ui_control_height()
        node%text_size = style_size(UI_BODY_STYLE)
        if (present(size)) node%text_size = max(1.0, size)
        if (area) then
            node%line_count = lines
            node%height = lines * text_line_height(node%text_size) + 2.0 * ui_input_padding()
        end if
        call decorate_from_input(ctx, node)

        old = value
        ! A host with native fields (the browser) reports the edited value itself.
        if (.not. node%disabled .and. input_host_value(ctx%input, trim(node%id), typed)) &
            value = typed
        if (input_host_submitted(ctx%input, trim(node%id))) did_submit = .true.
        st = ctx%state(trim(node%id))
        associate(s => ctx%states(st), inp => ctx%input)
            c = utf8_boundary(value, s%caret)
            old_caret = c
            m = utf8_boundary(value, s%mark)
            if (.not. node%disabled .and. node%focused) then
                if (.not. s%had_focus) then
                    old_caret = -1
                    if (.not. area) then
                        m = 0
                        c = len(value)
                    end if
                end if
                if (node%active .and. (inp%pointer_pressed .or. (inp%pointer_down .and. inp%drag_exceeded))) then
                    c = caret_under_pointer(s%scroll_x, s%scroll)
                    if (inp%pointer_pressed) m = c
                end if
                if (inp%double_click_id == node%id) then
                    m = word_before(utf8_next(value, c))
                    c = word_after(m)
                end if
                done = 0
                press = 0
                keys_done = 0
                do k = 1, inp%key_count
                    keys_done = k - 1
                    call insert_typed(inp%key_text_pos(k))
                    if (m /= c .and. any(inp%keys(k) == [KEY_BACKSPACE, KEY_DELETE])) then
                        call replace_selection("")
                        cycle
                    end if
                    select case (inp%keys(k))
                    case (KEY_BACKSPACE)
                        i = utf8_prev(value, c)
                        if (held(KEY_BACKSPACE, by_word())) i = word_before(c)
                        value = value(1:i) // value(c + 1:)
                        c = i
                        m = c
                    case (KEY_DELETE)
                        i = utf8_next(value, c)
                        if (held(KEY_DELETE, by_word())) i = word_after(c)
                        value = value(1:c) // value(i + 1:)
                    case (KEY_ARROW_LEFT)
                        i = utf8_prev(value, c)
                        if (held(KEY_ARROW_LEFT, by_word())) i = word_before(c)
                        c = i
                    case (KEY_ARROW_RIGHT)
                        i = utf8_next(value, c)
                        if (held(KEY_ARROW_RIGHT, by_word())) i = word_after(c)
                        c = i
                    case (KEY_HOME)
                        if (area) then
                            c = line_start(value, c)
                        else
                            c = 0
                        end if
                    case (KEY_END)
                        if (area) then
                            c = line_end(value, c)
                        else
                            c = len(value)
                        end if
                    case (KEY_ARROW_UP)
                        if (area) then
                            i = line_start(value, c)
                            if (i > 0) c = utf8_boundary(value, &
                                min(line_start(value, i - 1) + c - i, i - 1))
                        end if
                    case (KEY_ARROW_DOWN)
                        if (area) then
                            i = line_end(value, c)
                            if (i < len(value)) c = utf8_boundary(value, &
                                min(i + 1 + c - line_start(value, c), line_end(value, i + 1)))
                        end if
                    case (KEY_ENTER)
                        if (area) then
                            call replace_selection(new_line('a'))
                        else
                            did_submit = .true.
                        end if
                    end select
                    if (any(inp%keys(k) == [KEY_ARROW_LEFT, KEY_ARROW_RIGHT, KEY_HOME, KEY_END, KEY_ARROW_UP, &
                        KEY_ARROW_DOWN]) .and. .not. held(inp%keys(k), MOD_SHIFT)) m = c
                end do
                keys_done = inp%key_count
                call insert_typed(inp%text_len)
            end if
            call keep_in_view(s%scroll_x, s%scroll)
            s%had_focus = node%focused
            s%caret = c
            s%mark = m
            node%caret = c
            node%mark = m
        end associate
        changed = len(old) /= len(value)
        if (.not. changed) changed = old /= value
        if (changed .or. did_submit) ctx%followup = .true.
        if (present(submitted)) submitted = did_submit
        node%body = value
        call emit_at_current_position(ctx, node)

    contains

        subroutine insert_typed(upto)
            !! Insert typed bytes done+1..upto at the caret, skipping control
            !! bytes, and what was pressed between them with Ctrl or Meta.
            integer, intent(in) :: upto
            integer :: j, byte

            do j = done + 1, upto
                call commands_until(j - 1)
                byte = iachar(ctx%input%text(j:j))
                if (byte < 32 .or. byte == 127) cycle
                call replace_selection(ctx%input%text(j:j))
            end do
            done = max(done, upto)
            call commands_until(done)
        end subroutine insert_typed

        subroutine commands_until(typed_bytes)
            integer, intent(in) :: typed_bytes
            character(len=:), allocatable :: copied
            do while (press < ctx%input%press_shown)
                associate (p => ctx%input%presses(press + 1))
                    if (p%keys_before > keys_done) return
                    if (p%code > 0 .and. iand(p%mods, MOD_CTRL + MOD_META) /= 0 .and. p%text_at >= 0) then
                        if (p%text_at > typed_bytes) return
                        select case (achar(p%code))
                        case ('a')
                            m = 0
                            c = len(value)
                        case ('c')
                            call copy_selection()
                        case ('x')
                            call copy_selection()
                            if (m /= c .and. .not. node%secret) call replace_selection("")
                        case ('v')
                            call ctx%backend%clipboard_get(copied)
                            call paste(copied)
                        end select
                    end if
                end associate
                press = press + 1
            end do
        end subroutine commands_until

        subroutine paste(text)
            !! Lines become words of one line where the field has only one.
            character(*), intent(in) :: text
            character(len=:), allocatable :: clean
            integer :: j
            clean = ""
            do j = 1, len(text)
                if (text(j:j) == new_line('a') .and. area) then
                    clean = clean // text(j:j)
                else if (text(j:j) == new_line('a') .or. text(j:j) == achar(9)) then
                    if (j < len(text)) clean = clean // " "
                else if (iachar(text(j:j)) >= 32 .and. iachar(text(j:j)) /= 127) then
                    clean = clean // text(j:j)
                end if
            end do
            call replace_selection(clean)
        end subroutine paste

        subroutine replace_selection(text)
            character(*), intent(in) :: text
            integer :: from
            from = min(m, c)
            value = value(1:from) // text // value(max(m, c) + 1:)
            c = from + len(text)
            m = c
        end subroutine replace_selection

        subroutine copy_selection()
            if (m /= c .and. .not. node%secret) &
                call ctx%backend%clipboard_set(value(min(m, c) + 1:max(m, c)))
        end subroutine copy_selection

        logical function held(named, modifier)
            !! Whether the named key of this frame came with the modifier.
            integer, intent(in) :: named, modifier
            integer :: j
            held = .false.
            do j = 1, ctx%input%press_shown
                if (ctx%input%presses(j)%key == named .and. iand(ctx%input%presses(j)%mods, modifier) /= 0) &
                    held = .true.
            end do
        end function held

        integer function by_word()
            !! The modifier that turns steps by characters into steps by words.
            integer :: j
            by_word = MOD_CTRL
            do j = 1, ctx%input%press_shown
                if (ctx%input%presses(j)%mac) by_word = MOD_ALT
            end do
        end function by_word

        integer function word_before(at)
            !! Where words begin in a secret text is a secret too.
            integer, intent(in) :: at
            word_before = 0
            if (.not. node%secret) word_before = word_prev(value, at)
        end function word_before

        integer function word_after(at)
            integer, intent(in) :: at
            word_after = len(value)
            if (.not. node%secret) word_after = word_next(value, at)
        end function word_after

        function drawn(from, upto) result(shown)
            !! The bytes from + 1 to upto as the field shows them.
            integer, intent(in) :: from, upto
            character(len=:), allocatable :: shown
            shown = value(from + 1:upto)
            if (node%secret) shown = text_masked(shown)
        end function drawn

        integer function caret_under_pointer(scroll_x, scroll) result(at)
            real, intent(in) :: scroll_x, scroll
            integer :: j, from
            real :: px
            px = ctx%input%pointer_x - node%x - ui_input_padding() + scroll_x
            from = 0
            if (area) then
                do j = 1, int((ctx%input%pointer_y - node%y - ui_input_padding() + scroll) / &
                    text_line_height(node%text_size))
                    if (line_end(value, from) >= len(value)) exit
                    from = line_end(value, from) + 1
                end do
                at = from + text_caret_from_x(drawn(from, line_end(value, from)), node%text_size, px)
            else
                at = text_caret_from_x(drawn(0, len(value)), node%text_size, px)
                if (node%secret) at = nth_character(at / len(text_masked("x")))
            end if
        end function caret_under_pointer

        integer function nth_character(n) result(at)
            integer, intent(in) :: n
            integer :: j
            at = 0
            do j = 1, n
                at = utf8_next(value, at)
            end do
        end function nth_character

        subroutine keep_in_view(scroll_x, scroll)
            !! Scrolls by the least that shows a caret that moved.
            real, intent(inout) :: scroll_x, scroll
            real :: inner, at, lh, most
            integer :: from
            logical :: moved
            moved = node%focused .and. (c /= old_caret .or. len(value) /= len(old))
            inner = max(1.0, node%width - 2.0 * ui_input_padding())
            from = 0
            if (area) from = line_start(value, c)
            at = text_width(drawn(from, c), node%text_size)
            if (moved) scroll_x = max(at - inner, min(at, scroll_x))
            most = max(0.0, text_width(drawn(from, merge(line_end(value, c), len(value), area)), &
                node%text_size) - inner)
            if (.not. node%focused) most = 0.0
            scroll_x = max(0.0, min(most, scroll_x))
            if (area) then
                lh = text_line_height(node%text_size)
                inner = node%height - 2.0 * ui_input_padding()
                node%content_height = lh * real(1 + lines_in(value))
                scroll = scroll - input_wheel_for(ctx%input, trim(node%id)) * 3.0 * lh
                at = lh * real(lines_in(value(1:c)))
                if (moved) scroll = max(at + lh - inner, min(at, scroll))
                scroll = max(0.0, min(node%content_height - inner, scroll))
            end if
            node%scroll_x = scroll_x
            node%scroll = scroll
        end subroutine keep_in_view

    end function text_input

    pure integer function lines_in(s) result(n)
        !! How many lines end in `s`.
        character(*), intent(in) :: s
        integer :: i
        n = 0
        do i = 1, len(s)
            if (s(i:i) == new_line('a')) n = n + 1
        end do
    end function lines_in

    pure integer function line_start(s, c) result(at)
        !! Caret position at the start of the line that holds caret position `c`.
        character(*), intent(in) :: s
        integer, intent(in) :: c
        at = index(s(1:min(c, len(s))), new_line('a'), back=.true.)
    end function line_start

    pure integer function line_end(s, c) result(at)
        !! Caret position at the end of the line that holds caret position `c`.
        character(*), intent(in) :: s
        integer, intent(in) :: c
        at = index(s(min(c, len(s)) + 1:), new_line('a'))
        if (at == 0) then
            at = len(s)
        else
            at = min(c, len(s)) + at - 1
        end if
    end function line_end

    ! --- focus ----------------------------------------------------------------------------

    subroutine ui_focus(id, key)
        !! Moves the keyboard focus to the control `id` of this frame, with `key`
        !! in a loop. Called from the container the control is composed in, `id`
        !! is its own id; from anywhere else it is its id, or the end of its
        !! scoped id ("panel/name"), as long as one control of the frame has it. Ignored when no enabled
        !! control of this frame has that identity. The browser focuses the
        !! element without scrolling; a page rendered by fortui_html marks it
        !! `autofocus`.
        character(*), intent(in) :: id
        integer, intent(in), optional :: key
        type(fortui_context_t), pointer :: ctx

        ctx => get_default_context()
        if (.not. composing(ctx)) return
        ctx%focus_request = scoped_id(id, key)
        ctx%focus_name = plain_id(id, key)
    end subroutine ui_focus

    logical function ui_has_focus(id, key) result(has)
        !! True when the control `id` (named as for ui_focus) has the keyboard
        !! focus: keys of this frame go to it.
        character(*), intent(in) :: id
        integer, intent(in), optional :: key
        type(fortui_context_t), pointer :: ctx
        character(len=:), allocatable :: focus, name
        integer :: n
        has = .false.
        ctx => get_default_context()
        if (.not. composing(ctx)) return
        focus = trim(ctx%input%focus_id)
        if (len(focus) == 0) return
        if (focus == scoped_id(id, key)) then
            has = .true.
            return
        end if
        name = "/" // plain_id(id, key)
        n = len(name)
        if (len(focus) > n) has = focus(len(focus) - n + 1:) == name
    end function ui_has_focus

    subroutine ui_reveal(id, key)
        !! Scrolls the widget `id` of this frame (named as for ui_focus) into
        !! view: by the least movement, at once, and not at all when it is
        !! visible. Call it when something changed, such as a selection that
        !! moved, not in every frame. Only the browser scrolls pages; other
        !! backends and fortui_html ignore it.
        character(*), intent(in) :: id
        integer, intent(in), optional :: key
        type(fortui_context_t), pointer :: ctx

        ctx => get_default_context()
        if (.not. composing(ctx)) return
        ctx%reveal_request = scoped_id(id, key)
        ctx%reveal_name = plain_id(id, key)
    end subroutine ui_reveal

    function plain_id(id, key) result(full)
        !! `id` with `key` as a loop key, without the container scope.
        character(*), intent(in) :: id
        integer, intent(in), optional :: key
        character(len=:), allocatable :: full
        full = trim(id)
        if (present(key)) full = full // "#" // ui_str(key)
    end function plain_id

    ! --- helpers --------------------------------------------------------------------------

    real function icon_size(text_size)
        !! A symbol beside text of `text_size`: the look's icon size, else a
        !! little taller than the capitals.
        real, intent(in) :: text_size
        icon_size = real(nint(text_size * 1.25))
        if (theme%icon > 0.0) icon_size = theme%icon
    end function icon_size

    subroutine set_enabled(node, enabled)
        type(ui_node_t), intent(inout) :: node
        logical, intent(in), optional :: enabled
        node%disabled = .false.
        if (present(enabled)) node%disabled = .not. enabled
        node%focusable = .not. node%disabled
    end subroutine set_enabled

    subroutine decorate_from_input(ctx, node)
        type(fortui_context_t), intent(in) :: ctx
        type(ui_node_t), intent(inout) :: node

        call layout_place(node%height, node%x, node%y, node%width)
        node%hovered = pointed_at(ctx, node)
        if (len_trim(node%id) == 0 .or. node%disabled) return
        node%focused = input_focused(ctx%input, trim(node%id))
        node%active = input_active(ctx%input, trim(node%id))
    end subroutine decorate_from_input

    logical function pointed_at(ctx, node)
        !! The pointer is over the part of the node that shows, with nothing
        !! floating above it.
        type(fortui_context_t), intent(in) :: ctx
        type(ui_node_t), intent(in) :: node
        real :: clip(4)
        integer :: layer
        pointed_at = input_hovered(ctx%input, node%x, node%y, node%width, node%height)
        if (.not. pointed_at) return
        call layout_node_view(clip, layer)
        pointed_at = layer >= ctx%input%hover_layer
        if (clip(3) >= 0.0 .and. pointed_at) &
            pointed_at = input_hovered(ctx%input, clip(1), clip(2), clip(3), clip(4))
    end function pointed_at

    subroutine place_and_emit(ctx, node)
        type(fortui_context_t), intent(inout) :: ctx
        type(ui_node_t), intent(inout) :: node

        call layout_place(node%height, node%x, node%y, node%width)
        if (node%focusable) call decorate_from_input(ctx, node)
        call emit_at_current_position(ctx, node)
    end subroutine place_and_emit

    subroutine emit_at_current_position(ctx, node)
        type(fortui_context_t), intent(inout) :: ctx
        type(ui_node_t), intent(in) :: node
        type(ui_node_t) :: stamped
        integer :: ignored

        stamped = node
        call layout_node_view(stamped%clip, stamped%layer)
        stamped%box = layout_note_node()
        ignored = ctx%current_frame%append(stamped)
        call layout_advance(node%width, node%height)
    end subroutine emit_at_current_position

end module fortui_widgets
