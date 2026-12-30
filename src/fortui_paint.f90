module fortui_paint
    !! Theme painters: a semantic frame becomes a display list in physical pixels.
    !!
    !! Every graphical backend draws the same list, so a theme looks the same on
    !! all of them. Coordinates are physical pixels; edges of solid rectangles lie
    !! on whole pixels, so one-pixel lines stay one pixel wide and sharp. The
    !! classic painter draws Windows 95 controls from 1 px lines (2 px at scale 2);
    !! the fluent painter draws Fluent 2 controls (4 px corners, 1 px strokes, an
    !! accessible underline on fields, a two-tone focus outline) with antialiased
    !! rounded edges.
    !!
    !! Commands: filled rectangles with optional corner radius, border and a
    !! one-pixel checker pattern (dotted focus rectangles, scroll tracks), thick
    !! line segments, text runs (face, pixel size, colour; `h` is the line box),
    !! clip push/pop, and canvas nodes the backend realizes itself.
    use iso_fortran_env, only: int32
    use fortui_layout, only: KIND_DIALOG, KIND_SCROLL, KIND_POPUP, KIND_TOASTS
    use fortui_icons, only: icon_polylines, icon_path
    use fortui_icon_theme, only: icon_theme_lookup
    use fortui_scroll, only: scroll_thumb, scroll_arrow_size
    use fortui_theme, only: theme, STYLE_CLASSIC, STYLE_NATIVE, FACE_REGULAR, FACE_STRONG, FACE_MONO, &
        ROLE_LABEL, ROLE_CAPTION, theme_rgb
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_TEXT, UI_BUTTON, UI_LINK, UI_SLIDER, &
        UI_CHECKBOX, UI_TAB, UI_CANVAS, UI_SCROLL_TEXT, UI_TEXT_INPUT, UI_TEXT_AREA, UI_LIST_BOX, &
        UI_CHIP, UI_ICON, UI_SELECT, UI_MENU_ITEM, UI_SEPARATOR, UI_EMPHASIS_NORMAL, UI_CAPTION, UI_TONE_NORMAL, UI_TONE_POSITIVE, UI_TONE_NEGATIVE, UI_TONE_MUTED, &
        UI_TONE_ACCENT, UI_TONE_KEYWORD, UI_TONE_HUNK, UI_TONE_LINK, UI_TONE_ATTENTION, &
        UI_EMPHASIS_PRIMARY, UI_EMPHASIS_QUIET, style_weight, UI_GROUP, UI_PROGRESS, ui_scroll_padding, ui_node_shown
    use fortui_text, only: text_width, text_fit, text_line_height, TEXT_STYLE_REGULAR, &
        TEXT_STYLE_BOLD, TEXT_STYLE_MONO
    implicit none
    private

    integer, parameter, public :: PAINT_RECT = 1, PAINT_LINE = 2, PAINT_TEXT = 3, &
        PAINT_CLIP = 4, PAINT_UNCLIP = 5, PAINT_CANVAS = 6, PAINT_ICON = 7
    integer, parameter, public :: PATTERN_NONE = 0, PATTERN_CHECKER = 1
    ! The icon theme `fortui icons fetch fluent` installs.
    character(len=*), parameter :: FLUENT = 'FluentSystemIcons'

    type, public :: paint_cmd_t
        integer :: kind = 0
        !! Rectangle, clip, canvas and text box; a line runs from (x, y) to (w, h).
        !! PAINT_ICON: the text is the icon theme and the icon's name on two
        !! lines, `fill` tints icons of one colour, `face` is 1 when disabled.
        real :: x = 0.0, y = 0.0, w = 0.0, h = 0.0
        real :: radius = 0.0
        !! Border width (rectangles) or thickness (lines), in pixels.
        real :: border = 0.0
        integer(int32) :: fill = 0, stroke = 0
        !! PATTERN_CHECKER: `fill` on pixels with even x + y, `stroke` on the others.
        integer :: pattern = PATTERN_NONE
        integer :: text_first = 0, text_last = -1
        integer :: face = FACE_REGULAR
        real :: size = 0.0
        integer :: node = 0
    end type paint_cmd_t

    type, public :: paint_list_t
        type(paint_cmd_t), allocatable :: cmds(:)
        integer :: n = 0
        character(len=:), allocatable :: pool
        integer :: pool_len = 0
        real :: scale = 1.0
        integer(int32) :: background = 0
    contains
        procedure :: clear => list_clear
        procedure :: add => list_add
        procedure :: text_of => list_text_of
    end type paint_list_t

    public :: paint_frame, paint_face, face_weight

    ! State of the frame being painted.
    real :: s = 1.0, u = 1.0

contains

    ! --- list ----------------------------------------------------------------------

    subroutine list_clear(self)
        class(paint_list_t), intent(inout) :: self
        self%n = 0
        self%pool_len = 0
        if (.not. allocated(self%cmds)) allocate(self%cmds(256))
        if (.not. allocated(self%pool)) allocate(character(len=4096) :: self%pool)
    end subroutine list_clear

    subroutine list_add(self, cmd, text)
        class(paint_list_t), intent(inout) :: self
        type(paint_cmd_t), intent(in) :: cmd
        character(*), intent(in), optional :: text
        type(paint_cmd_t), allocatable :: grown(:)
        character(len=:), allocatable :: bigger

        if (self%n == size(self%cmds)) then
            allocate(grown(2 * size(self%cmds)))
            grown(1:self%n) = self%cmds(1:self%n)
            call move_alloc(grown, self%cmds)
        end if
        self%n = self%n + 1
        self%cmds(self%n) = cmd
        if (present(text)) then
            if (self%pool_len + len(text) > len(self%pool)) then
                allocate(character(len=2 * (len(self%pool) + len(text))) :: bigger)
                bigger(1:self%pool_len) = self%pool(1:self%pool_len)
                call move_alloc(bigger, self%pool)
            end if
            self%cmds(self%n)%text_first = self%pool_len + 1
            self%cmds(self%n)%text_last = self%pool_len + len(text)
            if (len(text) > 0) self%pool(self%pool_len + 1:self%pool_len + len(text)) = text
            self%pool_len = self%pool_len + len(text)
        end if
    end subroutine list_add

    function list_text_of(self, k) result(t)
        class(paint_list_t), intent(in) :: self
        integer, intent(in) :: k
        character(len=:), allocatable :: t
        t = self%pool(self%cmds(k)%text_first:self%cmds(k)%text_last)
    end function list_text_of

    pure integer function paint_face(weight) result(face)
        !! Font face of a TEXT_STYLE_* weight.
        integer, intent(in) :: weight
        face = FACE_REGULAR
        if (weight == TEXT_STYLE_BOLD) face = FACE_STRONG
        if (weight == TEXT_STYLE_MONO) face = FACE_MONO
    end function paint_face

    pure integer function face_weight(face) result(weight)
        integer, intent(in) :: face
        weight = TEXT_STYLE_REGULAR
        if (face == FACE_STRONG) weight = TEXT_STYLE_BOLD
        if (face == FACE_MONO) weight = TEXT_STYLE_MONO
    end function face_weight

    ! --- primitives (physical pixels) ------------------------------------------------

    subroutine rect(list, x, y, w, h, c, radius, border, stroke, pattern, stroke_only)
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        integer(int32), intent(in) :: c
        real, intent(in), optional :: radius, border
        integer(int32), intent(in), optional :: stroke
        integer, intent(in), optional :: pattern
        logical, intent(in), optional :: stroke_only
        type(paint_cmd_t) :: cmd

        if (w <= 0.0 .or. h <= 0.0) return
        cmd%kind = PAINT_RECT
        cmd%x = x
        cmd%y = y
        cmd%w = w
        cmd%h = h
        cmd%fill = c
        if (present(radius)) cmd%radius = radius
        if (present(border)) cmd%border = border
        if (present(stroke)) cmd%stroke = stroke
        if (present(pattern)) cmd%pattern = pattern
        if (present(stroke_only)) then
            if (stroke_only) cmd%fill = 0
        end if
        call list%add(cmd)
    end subroutine rect

    subroutine line(list, x0, y0, x1, y1, width, c)
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x0, y0, x1, y1, width
        integer(int32), intent(in) :: c
        type(paint_cmd_t) :: cmd
        cmd%kind = PAINT_LINE
        cmd%x = x0
        cmd%y = y0
        cmd%w = x1
        cmd%h = y1
        cmd%border = width
        cmd%fill = c
        call list%add(cmd)
    end subroutine line

    subroutine line_runs(list, node, first, last, x, y, line_h, face, text_size, s)
        !! Bytes `first` to `last` of the body in the tones of the runs over them.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: first, last, face
        real, intent(in) :: x, y, line_h, text_size, s
        integer :: r, a, b
        real :: tx
        a = first
        tx = x
        do r = 1, size(node%run_end)
            if (node%run_end(r) < a) cycle
            b = min(node%run_end(r), last)
            if (b >= a) then
                call text_run(list, node%body(a:b), tx, y, line_h, face, text_size * s, &
                    tone_colour(node%run_tone(r)))
                tx = tx + text_width(node%body(a:b), text_size, face_weight(face)) * s
            end if
            a = b + 1
            if (a > last) exit
        end do
    end subroutine line_runs

    subroutine text_run(list, str, x, y, line_h, face, size_px, c)
        !! Text whose line box starts at (x, y) and is `line_h` tall.
        type(paint_list_t), intent(inout) :: list
        character(*), intent(in) :: str
        real, intent(in) :: x, y, line_h, size_px
        integer, intent(in) :: face
        integer(int32), intent(in) :: c
        type(paint_cmd_t) :: cmd
        if (len(str) == 0) return
        cmd%kind = PAINT_TEXT
        cmd%x = real(nint(x))
        cmd%y = real(nint(y))
        cmd%w = 0.0
        cmd%h = line_h
        cmd%face = face
        cmd%size = size_px
        cmd%fill = c
        call list%add(cmd, str)
    end subroutine text_run

    subroutine clip(list, x, y, w, h)
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        type(paint_cmd_t) :: cmd
        cmd%kind = PAINT_CLIP
        cmd%x = x
        cmd%y = y
        cmd%w = max(0.0, w)
        cmd%h = max(0.0, h)
        call list%add(cmd)
    end subroutine clip

    subroutine unclip(list)
        type(paint_list_t), intent(inout) :: list
        type(paint_cmd_t) :: cmd
        cmd%kind = PAINT_UNCLIP
        call list%add(cmd)
    end subroutine unclip

    pure integer(int32) function with_alpha(c, a) result(out)
        !! `c` with alpha 0..255.
        integer(int32), intent(in) :: c
        integer, intent(in) :: a
        out = ior(iand(c, int(z'00FFFFFF', int32)), ishft(int(iand(a, 255), int32), 24))
    end function with_alpha

    ! --- frame -----------------------------------------------------------------------

    subroutine paint_frame(frame, scale, width, height, list, window)
        !! Display list of `frame` for a window of `width` x `height` pixels at
        !! `scale` pixels per logical unit, in the current theme; `window` in
        !! place of the theme's window colour.
        type(ui_frame_t), intent(in) :: frame
        real, intent(in) :: scale, width, height
        type(paint_list_t), intent(inout) :: list
        integer(int32), intent(in), optional :: window
        integer :: i, layer
        integer(int32) :: back

        call list%clear()
        list%scale = scale
        s = scale
        u = max(1.0, real(nint(scale)))
        back = theme%window
        if (present(window)) back = window
        list%background = back
        call rect(list, 0.0, 0.0, width, height, back)
        ! The page, then what floats above it, then a modal dialog: each layer
        ! with the containers that give it a surface first.
        do layer = 0, 2
            do i = 1, frame%box_count
                if (theme%kind /= STYLE_NATIVE .and. index(frame%boxes(i)%look, 'fui-grid-') == 1) then
                    if (box_layer(frame, i) == layer) call paint_grid_box(list, frame, i)
                end if
                associate(b => frame%boxes(i)%bounds, kind => frame%boxes(i)%kind)
                    if (layer == 1 .and. (kind == KIND_POPUP .or. kind == KIND_TOASTS) .and. &
                        theme%kind /= STYLE_NATIVE) then
                        if (kind == KIND_TOASTS) then
                            call rect(list, px(b(1)) + 2 * s, px(b(2)) + 4 * s, px(b(3)), &
                                px(b(4)) + 8 * s, with_alpha(0_int32, 40), radius=8 * s)
                        else if (theme%kind /= STYLE_CLASSIC) then
                            ! under the frame drawn 4 px around the items
                            call soft_shadow(list, px(b(1)) - 4 * s, px(b(2)) - 4 * s, &
                                px(b(3)) + 8 * s, px(b(4)) + 8 * s, 4)
                        end if
                        if (kind == KIND_POPUP .and. theme%kind == STYLE_CLASSIC) then
                            call raised(list, px(b(1)) - 3 * u, px(b(2)) - 3 * u, px(b(3)) + 6 * u, &
                                px(b(4)) + 6 * u)
                        else if (kind == KIND_POPUP) then
                            call rect(list, px(b(1)) - 4 * s, px(b(2)) - 4 * s, px(b(3)) + 8 * s, &
                                px(b(4)) + 8 * s, theme%surface, radius=8 * s, border=s, &
                                stroke=theme%outline_variant)
                        else
                            call rect(list, px(b(1)) - 8 * s, px(b(2)), px(b(3)) + 16 * s, &
                                px(b(4)) + 8 * s, theme%surface_high, radius=8 * s, border=s, &
                                stroke=theme%outline_variant)
                        end if
                    end if
                    if (layer == 2 .and. kind == KIND_DIALOG .and. theme%kind /= STYLE_NATIVE) then
                        call rect(list, 0.0, 0.0, width, height, with_alpha(0_int32, &
                            merge(56, 102, theme%kind == STYLE_CLASSIC)))
                        if (theme%kind /= STYLE_CLASSIC) &
                            call soft_shadow(list, px(b(1)), px(b(2)), px(b(3)), px(b(4)), 10)
                        if (theme%kind == STYLE_CLASSIC) then
                            call raised(list, px(b(1)), px(b(2)), px(b(3)), px(b(4)))
                        else
                            call rect(list, px(b(1)), px(b(2)), px(b(3)), px(b(4)), theme%surface, &
                                radius=8 * s, border=s, stroke=theme%outline_variant)
                        end if
                    end if
                end associate
            end do
            do i = 1, frame%count
                if (frame%nodes(i)%layer /= layer) cycle
                if (native_node(frame%nodes(i)%kind, frame%nodes(i)%layer)) cycle
                associate(c => frame%nodes(i)%clip)
                    if (c(3) >= 0.0) then
                        ! Wholly outside what a scroll container shows: nothing to draw.
                        if (frame%nodes(i)%y >= c(2) + c(4) .or. &
                            frame%nodes(i)%y + frame%nodes(i)%height <= c(2)) cycle
                        call clip(list, px(c(1)), px(c(2)), px(c(1) + c(3)) - px(c(1)), &
                            px(c(2) + c(4)) - px(c(2)))
                        call paint_node(list, frame, frame%nodes(i), i)
                        call unclip(list)
                    else
                        call paint_node(list, frame, frame%nodes(i), i)
                    end if
                end associate
            end do
            call scroll_bars(list, frame, layer)
        end do
        if (frame%tip > 0 .and. theme%kind /= STYLE_NATIVE) &
            call paint_tip(list, frame%nodes(frame%tip), width, height)
    end subroutine paint_frame

    subroutine paint_tip(list, node, width, height)
        !! The tooltip of a control: below it, or above where the window
        !! (`width` x `height`) ends.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real, intent(in) :: width, height
        real :: x, y, w, h, size, gap, pad
        character(len=:), allocatable :: str
        size = theme%text_size(ROLE_CAPTION)
        gap = real(nint(4.0 * s))
        pad = real(nint(merge(3.0, 8.0, theme%kind == STYLE_CLASSIC) * s))
        str = text_fit(trim(node%tooltip), size, (width - 2.0 * (gap + pad)) / s, TEXT_STYLE_REGULAR)
        w = real(ceiling(text_width(str, size) * s)) + 2.0 * pad
        h = real(nint(text_line_height(size) * s)) + 2.0 * real(nint(0.5 * pad))
        x = px(node%x + 0.5 * node%width) - real(nint(0.5 * w))
        x = max(gap, min(width - w - gap, x))
        y = px(node%y + node%height) + gap
        if (y + h + gap > height) y = px(node%y) - h - gap
        if (theme%kind == STYLE_CLASSIC) then
            call rect(list, x, y, w, h, theme%dark_shadow)
            call rect(list, x + u, y + u, w - 2.0 * u, h - 2.0 * u, theme_rgb(int(z'FFFFE1')))
        else
            call soft_shadow(list, x, y, w, h, 3)
            call rect(list, x, y, w, h, theme%surface_high, radius=4.0 * s, border=s, stroke=theme%outline_variant)
        end if
        call label(list, str, x + pad, y, h, size, TEXT_STYLE_REGULAR, theme%on_surface)
    end subroutine paint_tip

    subroutine soft_shadow(list, x, y, w, h, steps)
        !! What floats casts a shadow that fades out in `steps` steps of a
        !! logical unit and lies a little lower than the surface (x, y, w, h).
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        integer, intent(in) :: steps
        integer :: k
        real :: d, low
        low = real(steps) * s
        do k = steps, 1, -1
            d = real(k) * s
            call rect(list, x - d, y - d + 0.5 * low, w + 2 * d, h + 2 * d, with_alpha(0_int32, 9), &
                radius=8 * s + d)
        end do
    end subroutine soft_shadow

    logical function native_node(kind, layer)
        !! The host realizes this kind as a control of the system (theme macos).
        integer, intent(in) :: kind, layer
        native_node = .false.
        if (theme%kind /= STYLE_NATIVE) return
        select case (kind)
        case (UI_TEXT, UI_BUTTON, UI_CHECKBOX, UI_SCROLL_TEXT, UI_TEXT_INPUT, UI_TEXT_AREA, &
            UI_LIST_BOX, UI_ICON, UI_GROUP, UI_SLIDER, UI_TAB, UI_SELECT, UI_LINK, UI_MENU_ITEM)
            native_node = .true.
        case (UI_SEPARATOR)
            ! A separator of a menu, which is the system's; others stay painted.
            native_node = layer == 1
        end select
    end function native_node

    pure real function px(v)
        !! Logical coordinate to the nearest whole pixel.
        real, intent(in) :: v
        px = real(nint(v * s))
    end function px

    subroutine node_box(node, x, y, w, h)
        type(ui_node_t), intent(in) :: node
        real, intent(out) :: x, y, w, h
        x = px(node%x)
        y = px(node%y)
        w = max(1.0, px(node%x + node%width) - x)
        h = max(1.0, px(node%y + node%height) - y)
    end subroutine node_box

    integer(int32) function tone_colour(tone) result(c)
        integer, intent(in) :: tone
        select case (tone)
        case (UI_TONE_POSITIVE); c = theme%positive
        case (UI_TONE_NEGATIVE); c = theme%negative
        case (UI_TONE_MUTED); c = theme%on_surface_muted
            ! The accent as text: primary is a fill (Classic's is the button face).
        case (UI_TONE_ACCENT); c = theme%link
        case (UI_TONE_LINK); c = theme%link
        case (UI_TONE_ATTENTION); c = theme%attention
        case (UI_TONE_KEYWORD:UI_TONE_HUNK); c = theme%code(tone - UI_TONE_KEYWORD + 1)
        case default; c = theme%on_surface
        end select
    end function tone_colour

    subroutine label(list, str, x, y, h, size_l, weight, c, align_center, avail)
        !! One line of text vertically centred in [y, y + h) (pixels), from
        !! logical size `size_l`; centred horizontally in `avail` when asked.
        type(paint_list_t), intent(inout) :: list
        character(*), intent(in) :: str
        real, intent(in) :: x, y, h, size_l
        integer, intent(in) :: weight
        integer(int32), intent(in) :: c
        logical, intent(in), optional :: align_center
        real, intent(in), optional :: avail
        real :: lh, tx
        lh = real(nint(text_line_height(size_l) * s))
        tx = x
        if (present(align_center) .and. present(avail)) then
            if (align_center) tx = x + real(floor(0.5 * (avail - text_width(str, size_l, &
                weight) * s)))
        end if
        call text_run(list, str, tx, y + real(floor(0.5 * (h - lh))), lh, paint_face(weight), &
            size_l * s, c)
    end subroutine label

    subroutine paint_node(list, frame, node, index)
        type(paint_list_t), intent(inout) :: list
        type(ui_frame_t), intent(in) :: frame
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: index
        type(paint_cmd_t) :: cmd

        if (grid_cell(node)) then
            call paint_grid_cell(list, frame, node)
            return
        end if
        select case (node%kind)
        case (UI_TEXT, UI_LINK)
            call paint_text_node(list, node)
        case (UI_BUTTON)
            if (node%look == 'fui-tool') then
                call tool_button_paint(list, node)
            else if (allocated(node%icon) .or. aligned_start(node)) then
                call symbol_button(list, node)
            else if (theme%kind == STYLE_CLASSIC) then
                call classic_button(list, node)
            else
                call fluent_button(list, node)
            end if
        case (UI_SELECT)
            call symbol_button(list, node)
        case (UI_MENU_ITEM)
            if (node%look == 'fui-tree') then
                call paint_tree_item(list, node)
            else if (node%look == 'fui-menubar') then
                call paint_menu_title(list, node)
            else
                call paint_menu_item(list, node)
            end if
        case (UI_GROUP)
            call paint_group(list, node)
        case (UI_SEPARATOR)
            call paint_separator(list, node)
        case (UI_CHIP)
            call paint_chip(list, node)
        case (UI_ICON)
            call node_box(node, cmd%x, cmd%y, cmd%w, cmd%h)
            call icon_at(list, node%icon, cmd%x, cmd%y, min(cmd%w, cmd%h), &
                merge(theme%on_surface, tone_colour(node%tone), node%tone == UI_TONE_NORMAL))
        case (UI_CHECKBOX)
            if (theme%kind == STYLE_CLASSIC) then
                call classic_checkbox(list, node)
            else
                call fluent_checkbox(list, node)
            end if
        case (UI_PROGRESS)
            call paint_progress(list, node)
        case (UI_SLIDER)
            if (theme%kind == STYLE_CLASSIC) then
                call classic_slider(list, node)
            else
                call fluent_slider(list, node)
            end if
        case (UI_TAB)
            if (theme%kind == STYLE_CLASSIC) then
                call classic_tab(list, node)
            else
                call fluent_tab(list, node)
            end if
        case (UI_TEXT_INPUT, UI_TEXT_AREA)
            call paint_field(list, ui_node_shown(node))
        case (UI_SCROLL_TEXT, UI_LIST_BOX)
            call paint_scroll_text(list, node)
        case (UI_CANVAS)
            call node_box(node, cmd%x, cmd%y, cmd%w, cmd%h)
            cmd%kind = PAINT_CANVAS
            cmd%node = index
            cmd%fill = node%fill
            call list%add(cmd)
        end select
        if (frame%count < 0) return
    end subroutine paint_node

    ! --- text ------------------------------------------------------------------------

    subroutine paint_text_node(list, node)
        !! Text and links, with tone runs (code, diffs) and an underline for links.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, tx, lh
        integer :: weight, k, first, last
        integer(int32) :: c
        character(len=:), allocatable :: str

        call node_box(node, x, y, w, h)
        weight = style_weight(node%style)
        c = tone_colour(node%tone)
        if (node%style == UI_CAPTION .and. node%tone == UI_TONE_NORMAL) &
            c = theme%on_surface_muted
        if (node%kind == UI_LINK) c = theme%link
        if (node%disabled) c = theme%disabled
        str = trim(node%text)
        if (node%ellipsis) str = text_fit(str, node%text_size, node%width, weight)
        lh = real(nint(text_line_height(node%text_size) * s))
        if (node%line_count > 1) then
            do k = 1, node%line_count
                call label(list, node%text(node%lines(k)%first:node%lines(k)%last), x, &
                    px(node%y + node%lines(k)%y), lh, node%text_size, weight, c)
            end do
            return
        end if
        if (allocated(node%run_end) .and. .not. node%ellipsis) then
            tx = x
            first = 1
            do k = 1, size(node%run_end)
                last = min(len(str), node%run_end(k))
                if (last >= first) then
                    call label(list, str(first:last), tx, y, h, node%text_size, weight, &
                        tone_colour(node%run_tone(k)))
                    tx = tx + text_width(str(first:last), node%text_size, weight) * s
                end if
                first = last + 1
            end do
            if (first <= len(str)) call label(list, str(first:), tx, y, h, node%text_size, &
                weight, c)
        else
            call label(list, str, x, y, h, node%text_size, weight, c)
        end if
        if (node%kind == UI_LINK) then
            call rect(list, x, y + real(floor(0.5 * (h - lh))) + lh - u, real(nint( &
                text_width(str, node%text_size, weight) * s)), u, c)
            lh = merge(u, 4.0 * s, theme%kind == STYLE_CLASSIC)
            if (node%focused) call focus_rect(list, x - lh, y - 0.5 * lh, &
                real(nint(text_width(str, node%text_size, weight) * s)) + 2.0 * lh, h + lh)
        end if
    end subroutine paint_text_node

    subroutine dotted_box(list, x, y, w, h, c)
        !! A one-pixel dotted rectangle in `c`.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        integer(int32), intent(in) :: c
        call rect(list, x, y, w, u, c, stroke=0, pattern=PATTERN_CHECKER)
        call rect(list, x, y + h - u, w, u, c, stroke=0, pattern=PATTERN_CHECKER)
        call rect(list, x, y + u, u, h - 2.0 * u, c, stroke=0, pattern=PATTERN_CHECKER)
        call rect(list, x + w - u, y + u, u, h - 2.0 * u, c, stroke=0, pattern=PATTERN_CHECKER)
    end subroutine dotted_box

    subroutine focus_rect(list, x, y, w, h)
        !! Keyboard focus: a dotted rectangle (classic) or the Fluent focus outline.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        if (theme%kind == STYLE_CLASSIC) then
            call dotted_box(list, x, y, w, h, theme%focus)
        else
            call fluent_focus(list, x, y, w, h, 4.0 * s)
        end if
    end subroutine focus_rect

    ! --- classic (Windows 95) ---------------------------------------------------------

    subroutine paint_group(list, node)
        !! Classic: an etched frame from half the title's height with the title
        !! over it, as a Windows group box, which looks the same with the focus
        !! inside. Fluent: a card with a 1 px stroke,
        !! the brand colour while the focus is inside, and the title in it.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, th, ty, pad, tw
        call node_box(node, x, y, w, h)
        th = real(nint(text_line_height(node%text_size) * s))
        pad = real(nint(ui_scroll_padding() * s))
        tw = text_width(trim(node%text), node%text_size) * s
        if (theme%kind == STYLE_CLASSIC) then
            ty = y + real(floor(0.5 * th))
            call frame_lines(x + u, ty + u, w - u, h - (ty - y) - u, theme%hilight)
            call frame_lines(x, ty, w - u, h - (ty - y) - u, theme%shadow)
            if (len_trim(node%text) > 0) then
                call rect(list, x + 6.0 * u, y, tw + 4.0 * u, th, theme%face)
                call label(list, trim(node%text), x + 8.0 * u, y, th, node%text_size, &
                    TEXT_STYLE_REGULAR, theme%on_surface)
            end if
        else
            call rect(list, x, y, w, h, theme%surface, radius=4.0 * s, border=1.0 * s, &
                stroke=merge(theme%primary, theme%outline_variant, node%focused))
            if (len_trim(node%text) > 0) call label(list, trim(node%text), x + pad, &
                y + real(floor(0.5 * pad)), th, node%text_size, TEXT_STYLE_BOLD, &
                merge(theme%primary, theme%on_surface, node%focused))
        end if
    contains
        subroutine frame_lines(fx, fy, fw, fh, c)
            real, intent(in) :: fx, fy, fw, fh
            integer(int32), intent(in) :: c
            call rect(list, fx, fy, fw, u, c)
            call rect(list, fx, fy + fh - u, fw, u, c)
            call rect(list, fx, fy, u, fh, c)
            call rect(list, fx + fw - u, fy, u, fh, c)
        end subroutine frame_lines
    end subroutine paint_group

    subroutine bevel(list, x, y, w, h, tl_out, br_out, tl_in, br_in)
        !! Two-pixel 3D edge as DrawEdge draws it: top/left lines first, then
        !! bottom/right over the corners, outer pair then inner pair.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        integer(int32), intent(in) :: tl_out, br_out, tl_in, br_in
        call rect(list, x, y, w - u, u, tl_out)
        call rect(list, x, y, u, h - u, tl_out)
        call rect(list, x, y + h - u, w, u, br_out)
        call rect(list, x + w - u, y, u, h, br_out)
        call rect(list, x + u, y + u, w - 3.0 * u, u, tl_in)
        call rect(list, x + u, y + u, u, h - 3.0 * u, tl_in)
        call rect(list, x + u, y + h - 2.0 * u, w - 2.0 * u, u, br_in)
        call rect(list, x + w - 2.0 * u, y + u, u, h - 2.0 * u, br_in)
    end subroutine bevel

    subroutine raised(list, x, y, w, h)
        !! Push button edge: white and black outside, light grey and grey inside.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        call rect(list, x, y, w, h, theme%face)
        call bevel(list, x, y, w, h, theme%hilight, theme%dark_shadow, theme%light, &
            theme%shadow)
    end subroutine raised

    subroutine sunken_field(list, x, y, w, h, fill)
        !! Edit field and check box edge: grey and white outside, black and light
        !! grey inside.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        integer(int32), intent(in) :: fill
        call rect(list, x, y, w, h, fill)
        call bevel(list, x, y, w, h, theme%shadow, theme%hilight, theme%dark_shadow, &
            theme%light)
    end subroutine sunken_field

    subroutine etched_text(list, str, x, y, h, size_l, weight, center, avail)
        !! Disabled text: white copy one pixel down-right, grey on top.
        type(paint_list_t), intent(inout) :: list
        character(*), intent(in) :: str
        real, intent(in) :: x, y, h, size_l, avail
        integer, intent(in) :: weight
        logical, intent(in) :: center
        call label(list, str, x + u, y + u, h, size_l, weight, theme%hilight, center, avail)
        call label(list, str, x, y, h, size_l, weight, theme%shadow, center, avail)
    end subroutine etched_text

    subroutine classic_button(list, node)
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, d, pad
        integer :: weight
        logical :: framed
        character(len=:), allocatable :: str

        call node_box(node, x, y, w, h)
        weight = style_weight(ROLE_LABEL)
        framed = (node%emphasis == UI_EMPHASIS_PRIMARY .or. node%focused) .and. &
            .not. node%disabled
        if (framed) then
            call rect(list, x, y, w, h, theme%dark_shadow)
            x = x + u
            y = y + u
            w = w - 2.0 * u
            h = h - 2.0 * u
        end if
        d = 0.0
        if (node%checked .and. node%toggle) then
            ! Latched toggle: sunken as Windows 95 draws a pressed tool button.
            call rect(list, x, y, w, h, theme%light)
            call rect(list, x, y, w, u, theme%shadow)
            call rect(list, x, y, u, h, theme%shadow)
            call rect(list, x, y + h - u, w, u, theme%hilight)
            call rect(list, x + w - u, y, u, h, theme%hilight)
            d = u
        else if (node%active .and. node%hovered .and. .not. node%disabled) then
            ! Pressed: a flat grey line inside the black frame, label 1 px down-right.
            call rect(list, x, y, w, h, theme%face)
            call rect(list, x, y, w, u, theme%shadow)
            call rect(list, x, y + h - u, w, u, theme%shadow)
            call rect(list, x, y, u, h, theme%shadow)
            call rect(list, x + w - u, y, u, h, theme%shadow)
            d = u
        else
            call raised(list, x, y, w, h)
        end if
        pad = real(nint(ui_pad() * s))
        str = trim(node%text)
        if (node%ellipsis) str = text_fit(str, node%text_size, (w - 2.0 * pad) / s, weight)
        if (node%disabled) then
            call etched_text(list, str, x + d, y + d, h, node%text_size, weight, .true., w)
        else
            call label(list, str, x + d, y + d, h, node%text_size, weight, theme%on_surface, &
                .true., w)
        end if
        if (node%focused .and. .not. node%disabled) call focus_rect(list, x + 3.0 * u, &
            y + 3.0 * u, w - 6.0 * u, h - 6.0 * u)
    end subroutine classic_button

    real function ui_pad()
        ui_pad = theme%control_padding
    end function ui_pad

    subroutine classic_checkbox(list, node)
        !! 13 px sunken box with the 7 x 7 check glyph; dotted focus around the label.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, b, bx, by, lx, tw
        integer :: weight, r, c0
        integer(int32) :: ink, fill
        ! Check glyph rows (bit k = column k from the left), 7 x 7.
        integer, parameter :: glyph(7) = [1, 3, 71, 110, 124, 56, 16]

        call node_box(node, x, y, w, h)
        weight = style_weight(1)
        b = real(nint(theme%check_size * s))
        bx = x
        by = y + real(floor(0.5 * (h - b)))
        fill = theme%field
        if (node%disabled .or. (node%active .and. node%hovered)) fill = theme%face
        call sunken_field(list, bx, by, b, b, fill)
        ink = theme%on_field
        if (node%disabled) ink = theme%shadow
        if (node%checked) then
            do r = 1, 7
                do c0 = 0, 6
                    if (btest(glyph(r), 6 - c0)) call rect(list, bx + 3.0 * u + c0 * u, &
                        by + 2.0 * u + r * u, u, u, ink)
                end do
            end do
        end if
        lx = bx + b + real(nint(theme%check_gap * s))
        if (len_trim(node%text) == 0) return
        if (node%disabled) then
            call etched_text(list, trim(node%text), lx, y, h, node%text_size, weight, &
                .false., 0.0)
        else
            call label(list, trim(node%text), lx, y, h, node%text_size, weight, &
                theme%on_surface)
        end if
        if (node%focused) then
            tw = real(nint(text_width(trim(node%text), node%text_size, weight) * s))
            call focus_rect(list, lx - u, by - u, tw + 3.0 * u, b + 2.0 * u)
        end if
    end subroutine classic_checkbox

    subroutine classic_slider(list, node)
        !! Trackbar: a 4 px sunken channel and an 11 x 21 raised thumb.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, tw, th, cx, cy, f
        call node_box(node, x, y, w, h)
        tw = real(nint(theme%slider_thumb * s))
        th = min(h - 2.0 * u, real(nint(21.0 * s)))
        cy = y + real(floor(0.5 * h))
        call bevel(list, x + real(floor(0.5 * tw)), cy - 2.0 * u, w - tw, 4.0 * u, &
            theme%shadow, theme%hilight, theme%dark_shadow, theme%light)
        f = slider_fraction(node)
        cx = x + real(nint(f * (w - tw)))
        call pointed_thumb(list, cx, y + real(floor(0.5 * (h - th))), tw, th)
        if (node%focused) call focus_rect(list, x, y, w, h)
    end subroutine classic_slider

    subroutine pointed_thumb(list, x, y, w, h)
        !! Trackbar thumb pointing down: a raised block whose lower part narrows
        !! two pixels per row, white and light grey on the left, black and grey on
        !! the right, as Windows 95 draws it.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h
        real :: tip, body, ty
        integer :: r, n
        n = nint(0.5 * (w / u - 1.0))
        tip = real(n) * u
        body = h - tip
        call rect(list, x, y, w, body, theme%face)
        call rect(list, x, y, w - u, u, theme%hilight)
        call rect(list, x, y, u, body, theme%hilight)
        call rect(list, x + u, y + u, w - 3.0 * u, u, theme%light)
        call rect(list, x + u, y + u, u, body - u, theme%light)
        call rect(list, x + w - u, y, u, body, theme%dark_shadow)
        call rect(list, x + w - 2.0 * u, y + u, u, body - u, theme%shadow)
        do r = 0, n - 1
            ty = y + body + real(r) * u
            call rect(list, x + real(r + 1) * u, ty, w - real(2 * r + 2) * u, u, theme%face)
            call rect(list, x + real(r) * u, ty, u, u, theme%hilight)
            call rect(list, x + real(r + 1) * u, ty, u, u, theme%light)
            call rect(list, x + w - real(r + 1) * u, ty, u, u, theme%dark_shadow)
            call rect(list, x + w - real(r + 2) * u, ty, u, u, theme%shadow)
        end do
        call rect(list, x + real(n) * u, y + body + real(n) * u - u, u, u, theme%dark_shadow)
    end subroutine pointed_thumb

    subroutine paint_progress(list, node)
        !! Fluent: a rounded rail filled with the brand colour. Classic: blocks
        !! in a sunken field.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, part, block, at
        call node_box(node, x, y, w, h)
        part = slider_fraction(node)
        if (theme%kind /= STYLE_CLASSIC) then
            call rect(list, x, y, w, h, theme%outline_variant, radius=0.5 * h)
            if (part > 0.0) call rect(list, x, y, max(h, part * w), h, theme%primary, radius=0.5 * h)
            return
        end if
        call sunken_field(list, x, y, w, h, theme%face)
        block = real(nint(0.6 * (h - 6.0 * u)))
        at = x + 3.0 * u
        do while (at + block <= x + 3.0 * u + part * (w - 6.0 * u) + 0.5)
            call rect(list, at, y + 3.0 * u, block, h - 6.0 * u, theme%caption)
            at = at + block + 2.0 * u
        end do
    end subroutine paint_progress

    real function slider_fraction(node)
        type(ui_node_t), intent(in) :: node
        slider_fraction = 0.0
        if (node%max_value > node%min_value) slider_fraction = (node%value - &
            node%min_value) / (node%max_value - node%min_value)
        slider_fraction = max(0.0, min(1.0, slider_fraction))
    end function slider_fraction

    subroutine classic_tab(list, node)
        !! Tab: white left/top edge with cut corners, grey and black on the right;
        !! unselected tabs sit 2 px lower on the panel's white top line.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, top, tw
        integer :: weight
        call node_box(node, x, y, w, h)
        weight = style_weight(ROLE_LABEL)
        top = y
        if (.not. node%checked) then
            top = y + 2.0 * u
            call rect(list, x, y + h - u, w, u, theme%hilight)
        end if
        call rect(list, x, top, w, y + h - top - merge(0.0, u, node%checked), theme%face)
        call rect(list, x, top + 2.0 * u, u, y + h - top - 2.0 * u - merge(0.0, u, &
            node%checked), theme%hilight)
        call rect(list, x + u, top + u, u, u, theme%hilight)
        call rect(list, x + 2.0 * u, top, w - 4.0 * u, u, theme%hilight)
        call rect(list, x + w - 2.0 * u, top + u, u, u, theme%dark_shadow)
        call rect(list, x + w - u, top + 2.0 * u, u, y + h - top - 2.0 * u - &
            merge(0.0, u, node%checked), theme%dark_shadow)
        call rect(list, x + w - 2.0 * u, top + 2.0 * u, u, y + h - top - 2.0 * u - &
            merge(0.0, u, node%checked), theme%shadow)
        call label(list, text_fit(trim(node%text), node%text_size, w / s - 8.0, weight), x, &
            top, y + h - top, node%text_size, weight, merge(theme%shadow, theme%on_surface, &
            node%disabled), .true., w)
        if (node%focused) then
            tw = real(nint(text_width(trim(node%text), node%text_size, weight) * s))
            call focus_rect(list, x + real(floor(0.5 * (w - tw))) - 2.0 * u, top + 3.0 * u, &
                tw + 4.0 * u, y + h - top - 6.0 * u)
        end if
    end subroutine classic_tab

    ! --- fluent 2 ---------------------------------------------------------------------

    integer(int32) function tint(strength)
        !! The fill of what has no surface of its own: visible on the window as
        !! well as on a card.
        integer, intent(in) :: strength
        tint = with_alpha(theme%on_surface, strength)
    end function tint

    subroutine fluent_focus(list, x, y, w, h, r)
        !! Fluent focus indicator: a 2 px outline in the focus colour over the
        !! control's edge with a 1 px inner line in the background colour.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h, r
        call rect(list, x, y, w, h, 0, radius=r, border=2.0 * s, stroke=theme%focus)
        call rect(list, x + 2.0 * s, y + 2.0 * s, w - 4.0 * s, h - 4.0 * s, 0, &
            radius=max(0.0, r - 2.0 * s), border=1.0 * s, stroke=theme%surface)
    end subroutine fluent_focus

    subroutine fluent_button(list, node)
        !! Secondary (normal), primary (brand) and subtle (quiet) buttons: 4 px
        !! corners, a 1 px stroke on secondary buttons, Body1 Strong labels, hover
        !! and pressed fills from the Fluent neutral ramp.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, r
        integer(int32) :: fill, stroke, ink
        integer :: weight
        character(len=:), allocatable :: str

        call node_box(node, x, y, w, h)
        weight = style_weight(ROLE_LABEL)
        r = theme%control_radius * s
        select case (node%emphasis)
        case (UI_EMPHASIS_PRIMARY)
            fill = theme%primary
            if (node%hovered) fill = theme%dark_shadow
            if (node%active .and. node%hovered) fill = theme%caption
            stroke = 0
            ink = theme%on_primary
        case (UI_EMPHASIS_QUIET)
            fill = 0
            if (node%hovered) fill = tint(18)
            if (node%active .and. node%hovered) fill = tint(32)
            stroke = 0
            ink = theme%on_surface
        case default
            fill = theme%surface
            stroke = theme%outline_variant
            if (node%hovered) then
                fill = theme%hilight
                stroke = theme%shadow
            end if
            if (node%active .and. node%hovered) fill = theme%light
            ink = theme%on_surface
        end select
        if (node%toggle .and. node%checked .and. node%emphasis /= UI_EMPHASIS_PRIMARY) then
            ! Selected toggle: a fill of its own and an accessible stroke.
            fill = theme%chosen
            stroke = theme%shadow
        end if
        if (node%disabled) then
            fill = merge(0, theme%surface_high, node%emphasis == UI_EMPHASIS_QUIET)
            stroke = merge(0, theme%disabled_edge, node%emphasis == UI_EMPHASIS_QUIET)
            ink = theme%disabled
        end if
        if (fill /= 0 .or. stroke /= 0) call rect(list, x, y, w, h, fill, radius=r, &
            border=merge(1.0 * s, 0.0, stroke /= 0), stroke=stroke)
        str = trim(node%text)
        if (node%ellipsis) str = text_fit(str, node%text_size, w / s - 2.0 * ui_pad(), weight)
        call label(list, str, x, y, h, node%text_size, weight, ink, .true., w)
        if (node%focused .and. .not. node%disabled) call fluent_focus(list, x, y, w, h, r)
    end subroutine fluent_button

    subroutine fluent_checkbox(list, node)
        !! 16 px box with 2 px corners: an accessible 1 px stroke, brand fill and a
        !! white check when checked.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, b, bx, by, lx, q
        integer :: weight
        integer(int32) :: ink

        call node_box(node, x, y, w, h)
        weight = style_weight(1)
        b = real(nint(theme%check_size * s))
        bx = x
        by = y + real(floor(0.5 * (h - b)))
        if (node%checked) then
            call rect(list, bx, by, b, b, merge(theme%disabled, merge(theme%dark_shadow, &
                theme%primary, node%hovered), node%disabled), radius=2.0 * s)
            q = b / 16.0
            call line(list, bx + 3.5 * q, by + 8.2 * q, bx + 6.5 * q, by + 11.2 * q, 1.5 * s, &
                theme%on_primary)
            call line(list, bx + 6.5 * q, by + 11.2 * q, bx + 12.5 * q, by + 5.0 * q, 1.5 * s, &
                theme%on_primary)
        else
            call rect(list, bx, by, b, b, theme%field, radius=2.0 * s, border=1.0 * s, &
                stroke=merge(theme%disabled, merge(theme%on_surface, theme%outline, &
                node%hovered), node%disabled))
        end if
        lx = bx + b + real(nint(theme%check_gap * s))
        ink = merge(theme%disabled, theme%on_surface, node%disabled)
        if (len_trim(node%text) > 0) call label(list, trim(node%text), lx, y, h, &
            node%text_size, weight, ink)
        if (node%focused) call fluent_focus(list, bx - 3.0 * s, by - 3.0 * s, b + 6.0 * s, &
            b + 6.0 * s, 4.0 * s)
    end subroutine fluent_checkbox

    subroutine fluent_slider(list, node)
        !! 4 px rail in the accessible stroke colour, brand progress, and a 20 px
        !! thumb: a white disc with a brand centre that grows under the pointer.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, t, r, cx, cy, ri
        integer(int32) :: active
        call node_box(node, x, y, w, h)
        r = 0.5 * real(nint(theme%slider_thumb * s))
        t = 4.0 * s
        cy = y + 0.5 * h
        cx = x + r + slider_fraction(node) * (w - 2.0 * r)
        active = merge(theme%disabled, merge(theme%dark_shadow, theme%primary, node%hovered), &
            node%disabled)
        call rect(list, x + r, cy - 0.5 * t, w - 2.0 * r, t, merge(theme%disabled_edge, theme%outline, &
            node%disabled), radius=0.5 * t)
        call rect(list, x + r, cy - 0.5 * t, cx - x - r, t, active, radius=0.5 * t)
        call rect(list, cx - r, cy - r, 2.0 * r, 2.0 * r, theme%surface, radius=r, &
            border=1.0 * s, stroke=theme%outline_variant)
        ri = merge(0.35, 0.3, node%hovered .or. node%active) * 2.0 * r
        call rect(list, cx - ri, cy - ri, 2.0 * ri, 2.0 * ri, active, radius=ri)
        if (node%focused) call fluent_focus(list, cx - r - 3.0 * s, cy - r - 3.0 * s, &
            2.0 * r + 6.0 * s, 2.0 * r + 6.0 * s, r + 3.0 * s)
    end subroutine fluent_slider

    subroutine fluent_tab(list, node)
        !! TabList tab: Body1 label (semibold when selected), a 3 px brand
        !! indicator under the label, a grey one under a hovered tab.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, tw
        integer :: weight
        integer(int32) :: ink
        character(len=:), allocatable :: str
        call node_box(node, x, y, w, h)
        weight = merge(style_weight(ROLE_LABEL), style_weight(1), node%checked)
        ink = merge(theme%on_surface, theme%on_surface_muted, node%checked .or. node%hovered)
        if (node%disabled) ink = theme%disabled
        str = text_fit(trim(node%text), node%text_size, w / s - 20.0, weight)
        call label(list, str, x, y, h, node%text_size, weight, ink, .true., w)
        tw = real(nint(text_width(str, node%text_size, weight) * s))
        if (node%checked) then
            call rect(list, x + real(floor(0.5 * (w - tw))), y + h - 3.0 * s - 6.0 * s, tw, &
                3.0 * s, theme%primary, radius=1.5 * s)
        else if (node%hovered .and. .not. node%disabled) then
            call rect(list, x + real(floor(0.5 * (w - tw))), y + h - 3.0 * s - 6.0 * s, tw, &
                3.0 * s, theme%shadow, radius=1.5 * s)
        end if
        if (node%focused) call fluent_focus(list, x + 2.0 * s, y + 4.0 * s, w - 4.0 * s, &
            h - 8.0 * s, 4.0 * s)
    end subroutine fluent_tab


    ! --- fields and scrolling text ---------------------------------------------------

    subroutine paint_field(list, node)
        !! Single- and multi-line text fields: sunken white field (classic) or an
        !! Fluent field with its underline, placeholder, text and caret.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, pad, lh, tx, ty, caret_x
        integer :: first, last, row, caret_row
        integer(int32) :: ink

        call node_box(node, x, y, w, h)
        pad = real(nint(theme%input_padding * s))
        if (theme%kind == STYLE_CLASSIC) then
            call sunken_field(list, x, y, w, h, merge(theme%face, theme%field, node%disabled))
        else
            ! Fluent: 1 px stroke, a darker bottom stroke that turns into a 2 px
            ! brand underline with the focus.
            call rect(list, x, y, w, h, merge(theme%surface_high, theme%field, node%disabled), &
                radius=4.0 * s, border=1.0 * s, stroke=merge(theme%disabled_edge, &
                merge(theme%shadow, theme%outline_variant, node%hovered), node%disabled))
            if (.not. node%disabled) then
                call clip(list, x, y + h - 4.0 * s, w, 4.0 * s)
                call rect(list, x, y, w, h, 0, radius=4.0 * s, border=1.0 * s, &
                    stroke=merge(theme%on_surface_muted, theme%outline, node%hovered))
                call unclip(list)
                if (node%focused) call rect(list, x + 1.0 * s, y + h - 2.0 * s, w - 2.0 * s, &
                    2.0 * s, theme%primary, radius=1.0 * s)
            end if
        end if
        call clip(list, x + 2.0 * u, y + 2.0 * u, w - 4.0 * u, h - 4.0 * u)
        lh = real(nint(text_line_height(node%text_size) * s))
        ink = merge(theme%disabled, theme%on_field, node%disabled)
        if (node%kind == UI_TEXT_INPUT) then
            ty = y + real(floor(0.5 * (h - lh)))
            caret_x = 0.0
            if (node%caret > 0 .and. allocated(node%body)) caret_x = real(nint(text_width( &
                node%body(1:min(node%caret, len(node%body))), node%text_size) * s))
            tx = x + pad - real(nint(node%scroll_x * s))
            if (.not. allocated(node%body)) then
                call placeholder(list, node, x + pad, ty, lh)
            else if (len(node%body) == 0) then
                call placeholder(list, node, x + pad, ty, lh)
            else
                call text_run(list, node%body, tx, ty, lh, FACE_REGULAR, node%text_size * s, ink)
                call selected(list, node, 1, len(node%body), tx, ty, lh)
            end if
            if (node%focused) call caret(list, tx + caret_x, ty, lh)
        else
            tx = x + pad - real(nint(node%scroll_x * s))
            ty = y + pad - real(nint(node%scroll / text_line_height(node%text_size) * lh))
            caret_row = 0
            caret_x = 0.0
            if (.not. allocated(node%body)) then
                call placeholder(list, node, x + pad, ty, lh)
            else if (len(node%body) == 0) then
                call placeholder(list, node, x + pad, ty, lh)
            else
                first = 1
                row = 0
                do
                    last = index(node%body(first:), new_line('a'))
                    if (last == 0) then
                        last = len(node%body)
                    else
                        last = first + last - 2
                    end if
                    if (last >= first) call text_run(list, node%body(first:last), tx, &
                        ty + row * lh, lh, FACE_REGULAR, node%text_size * s, ink)
                    call selected(list, node, first, last, tx, ty + row * lh, lh)
                    if (node%caret >= first - 1 .and. node%caret <= last) then
                        caret_row = row
                        caret_x = 0.0
                        if (node%caret >= first) caret_x = real(nint(text_width( &
                            node%body(first:node%caret), node%text_size) * s))
                    end if
                    if (last >= len(node%body)) exit
                    first = last + 2
                    row = row + 1
                    if (first > len(node%body)) then
                        if (node%caret >= len(node%body)) then
                            caret_row = row
                            caret_x = 0.0
                        end if
                        exit
                    end if
                end do
            end if
            if (node%focused) call caret(list, tx + caret_x, ty + caret_row * lh, lh)
        end if
        call unclip(list)
        if (node%kind == UI_TEXT_AREA .and. node%content_height + 2.0 * theme%input_padding > node%height + 0.5) &
            call thin_thumb(list, x + w - 7.0 * s, y + 3.0 * s, 4.0 * s, h - 6.0 * s, &
            node%height / (node%content_height + 2.0 * theme%input_padding), &
            node%scroll / (node%content_height + 2.0 * theme%input_padding - node%height))
    end subroutine paint_field

    subroutine selected(list, node, first, last, x, y, lh)
        !! What is selected of the bytes `first` to `last`, a line of the field
        !! that starts at x.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: first, last
        real, intent(in) :: x, y, lh
        integer :: a, b
        real :: left, right
        a = max(first, min(node%mark, node%caret) + 1)
        b = min(last, max(node%mark, node%caret))
        if (.not. node%focused .or. b < a) return
        left = real(nint(text_width(node%body(first:a - 1), node%text_size) * s))
        right = real(nint(text_width(node%body(first:b), node%text_size) * s))
        call rect(list, x + left, y, right - left, lh, theme%selection)
        call text_run(list, node%body(a:b), x + left, y, lh, FACE_REGULAR, node%text_size * s, theme%on_selection)
    end subroutine selected

    subroutine placeholder(list, node, x, y, lh)
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real, intent(in) :: x, y, lh
        if (len_trim(node%text) == 0) return
        call text_run(list, trim(node%text), x, y, lh, FACE_REGULAR, node%text_size * s, &
            merge(theme%shadow, theme%on_surface_muted, theme%kind == STYLE_CLASSIC))
    end subroutine placeholder

    subroutine caret(list, x, y, lh)
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, lh
        if (theme%kind == STYLE_CLASSIC) then
            call rect(list, real(nint(x)), y, u, lh, theme%on_field)
        else
            call rect(list, real(nint(x)), y + 2.0 * s, real(max(1, nint(s))), lh - 4.0 * s, &
                theme%on_field)
        end if
    end subroutine caret

    subroutine paint_scroll_text(list, node)
        !! Wrapped lines in a field, with a scroll bar when they do not fit: Windows
        !! 95 arrows, dithered track and raised thumb, or a thin rounded M3 thumb.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, top, ly, lh, total, sw, pad
        integer :: i
        logical :: selected
        integer(int32) :: ink

        call node_box(node, x, y, w, h)
        pad = real(nint(theme%scroll_padding * s))
        if (theme%kind == STYLE_CLASSIC) then
            call sunken_field(list, x, y, w, h, theme%field)
        else
            call rect(list, x, y, w, h, theme%surface, radius=4.0 * s, border=1.0 * s, &
                stroke=theme%outline_variant)
        end if
        call clip(list, x + 2.0 * u, y + 2.0 * u, w - 4.0 * u, h - 4.0 * u)
        top = y + pad - real(nint(node%scroll * s))
        do i = 1, node%line_count
            associate(ln => node%lines(i))
                lh = real(nint(text_line_height(ln%size) * s))
                ly = top + real(nint(ln%y * s))
                if (ly + lh < y) cycle
                if (ly > y + h) exit
                ink = theme%on_field
                selected = node%kind == UI_LIST_BOX .and. i == nint(node%value)
                if (selected) then
                    call rect(list, x + 2 * u, ly, w - 4 * u, lh, theme%selection)
                    ink = theme%on_selection
                    if (node%focused) then
                        call rect(list, x + 2 * u, ly, w - 4 * u, lh, theme%primary)
                        ink = theme%on_primary
                        if (theme%kind == STYLE_CLASSIC) then
                            call rect(list, x + 2 * u, ly, w - 4 * u, lh, theme%caption)
                            ink = theme%on_caption
                            ! Windows 95 marks the focused list by a dotted
                            ! rectangle on its selected item, light on the dark bar.
                            call dotted_box(list, x + 2 * u, ly, w - 4 * u, lh, theme%on_caption)
                        end if
                    end if
                end if
                if (ln%last < ln%first) cycle
                ! A selected row takes the selection's ink alone: tones made for
                ! the field are unreadable on it.
                if (allocated(node%run_end) .and. .not. selected) then
                    call line_runs(list, node, ln%first, ln%last, x + pad, ly, lh, &
                        paint_face(ln%style), ln%size, s)
                else
                    call text_run(list, node%body(ln%first:ln%last), x + pad, ly, lh, &
                        paint_face(ln%style), ln%size * s, ink)
                end if
            end associate
        end do
        call unclip(list)
        if (node%focused .and. node%kind == UI_SCROLL_TEXT) then
            if (theme%kind == STYLE_CLASSIC) call dotted_box(list, x + 3 * u, y + 3 * u, w - 6 * u, h - 6 * u, theme%focus)
            if (theme%kind /= STYLE_CLASSIC) call fluent_focus(list, x, y, w, h, 4.0 * s)
        end if
        total = node%content_height + 2.0 * theme%scroll_padding
        if (total <= node%height) return
        sw = theme%scrollbar_width * s
        if (theme%kind == STYLE_CLASSIC) then
            ! Inside the field's 2 px edge.
            call scroll_bar(list, x + w - 2.0 * u - real(nint(sw)), y + 2.0 * u, real(nint(sw)), &
                h - 4.0 * u, node%height, total, node%scroll, node%hovered)
        else
            call scroll_bar(list, x + w - sw, y, sw, h, node%height, total, node%scroll, node%hovered)
        end if
    end subroutine paint_scroll_text

    subroutine scroll_bar(list, x, y, w, h, viewport, total, offset, lit)
        !! A scroll bar at (x, y, w, h) in pixels: classic arrows, a dithered
        !! track and a raised thumb, or a rounded thumb alone, darker when `lit`.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h, viewport, total, offset
        logical, intent(in) :: lit
        real :: track, top, length, arrow_h
        arrow_h = real(nint(scroll_arrow_size() * s))
        track = h - 2.0 * arrow_h
        call scroll_thumb(track / s, viewport, total, offset, top, length)
        if (theme%kind == STYLE_CLASSIC) then
            call raised(list, x, y, w, arrow_h)
            call arrow(list, x, y, arrow_h, .true.)
            call raised(list, x, y + h - arrow_h, w, arrow_h)
            call arrow(list, x, y + h - arrow_h, arrow_h, .false.)
            call rect(list, x, y + arrow_h, w, track, theme%hilight, stroke=theme%face, pattern=PATTERN_CHECKER)
            call raised(list, x, y + arrow_h + real(nint(top * s)), w, real(nint(length * s)))
        else
            call rect(list, x + 2.0 * s, y + top * s + 2.0 * s, w - 4.0 * s, length * s - 4.0 * s, &
                with_alpha(theme%on_surface_muted, merge(200, 140, lit)), radius=0.5 * (w - 4.0 * s))
        end if
    end subroutine scroll_bar

    subroutine thin_thumb(list, x, y, w, h, part, at)
        !! The thumb of a thin scroll bar over [y, y + h): `part` of the content
        !! shows, scrolled to `at` (0 the start, 1 the end).
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, w, h, part, at
        real :: th
        th = min(h, max(16.0 * s, h * part))
        call rect(list, x, y + (h - th) * max(0.0, min(1.0, at)), w, th, &
            with_alpha(theme%on_surface_muted, 140), radius=0.5 * w)
    end subroutine thin_thumb

    subroutine arrow(list, x, y, size, up)
        !! The 7 x 4 black triangle of a scroll bar button.
        type(paint_list_t), intent(inout) :: list
        real, intent(in) :: x, y, size
        logical, intent(in) :: up
        real :: cx, cy
        integer :: r
        cx = x + real(floor(0.5 * (size - 7.0 * u)))
        cy = y + real(floor(0.5 * (size - 4.0 * u)))
        do r = 0, 3
            if (up) then
                call rect(list, cx + (3 - r) * u, cy + r * u, (2 * r + 1) * u, u, &
                    theme%dark_shadow)
            else
                call rect(list, cx + r * u, cy + r * u, (7 - 2 * r) * u, u, theme%dark_shadow)
            end if
        end do
    end subroutine arrow


    ! --- symbols, chips, buttons with symbols, scroll bars ----------------------------

    logical function aligned_start(node)
        !! Buttons whose label starts at their left edge (data grid headings and cells).
        type(ui_node_t), intent(in) :: node
        aligned_start = node%look == 'fui-grid-head' .or. node%look == 'fui-grid-head-number' .or. &
            grid_cell(node)
    end function aligned_start

    logical function grid_cell(node)
        !! A cell of a data grid, `fui-grid-number` in a column of numbers.
        type(ui_node_t), intent(in) :: node
        grid_cell = node%look == 'fui-grid-cell' .or. node%look == 'fui-grid-number'
    end function grid_cell

    subroutine paint_grid_box(list, frame, box)
        !! The line under the headings of a data grid and the fill of the row
        !! that is selected or under the pointer.
        type(paint_list_t), intent(inout) :: list
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: box
        integer(int32) :: fill
        real :: x, y, w, h, view(4)
        associate (b => frame%boxes(box))
            x = px(b%bounds(1))
            w = px(b%bounds(1) + b%bounds(3)) - x
            if (b%look == 'fui-grid-head') then
                if (theme%kind /= STYLE_CLASSIC) call rect(list, x, px(b%bounds(2) + b%bounds(4) + 1.0), &
                    w, max(1.0, real(nint(s))), theme%outline_variant)
                return
            end if
            fill = 0
            if (b%look == 'fui-grid-row-hovered' .and. theme%kind /= STYLE_CLASSIC) fill = tint(18)
            if (b%look == 'fui-grid-row-selected') fill = merge(theme%selection, theme%chosen, theme%kind == STYLE_CLASSIC)
            if (fill == 0) return
            y = px(b%bounds(2))
            h = px(b%bounds(2) + b%bounds(4)) - y
            view = frame%boxes(b%parent)%bounds
            call clip(list, px(view(1)), px(view(2)), px(view(1) + view(3)) - px(view(1)), &
                px(view(2) + view(4)) - px(view(2)))
            call rect(list, x, y, w, h, fill, radius=theme%control_radius * s)
            call unclip(list)
        end associate
    end subroutine paint_grid_box

    subroutine paint_grid_cell(list, frame, node)
        !! The text of a cell, numbers at the right. The first cell of a row
        !! carries the focus, whose ring surrounds the whole row.
        type(paint_list_t), intent(inout) :: list
        type(ui_frame_t), intent(in) :: frame
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, pad, tx
        integer(int32) :: ink
        character(len=:), allocatable :: str
        call node_box(node, x, y, w, h)
        pad = real(nint(ui_pad() * s))
        ink = theme%on_surface
        if (theme%kind == STYLE_CLASSIC .and. frame%boxes(node%box)%look == 'fui-grid-row-selected') &
            ink = theme%on_selection
        str = text_fit(trim(node%text), node%text_size, (w - 2.0 * pad) / s, TEXT_STYLE_REGULAR)
        tx = x + pad
        if (node%look == 'fui-grid-number') tx = x + w - pad - &
            real(nint(text_width(str, node%text_size, TEXT_STYLE_REGULAR) * s))
        call label(list, str, tx, y, h, node%text_size, TEXT_STYLE_REGULAR, ink)
        if (.not. node%focused) return
        w = px(frame%boxes(node%box)%bounds(1) + frame%boxes(node%box)%bounds(3)) - x
        if (theme%kind == STYLE_CLASSIC) then
            call dotted_box(list, x, y, w, h, ink)
        else
            call fluent_focus(list, x, y, w, h, theme%control_radius * s)
        end if
    end subroutine paint_grid_cell

    subroutine icon_at(list, name, x, y, size_px, c)
        !! Icon `name` in the square at (x, y) of `size_px` pixels: from the
        !! look's icon theme where installed, else the symbol of fortui_icons.
        type(paint_list_t), intent(inout) :: list
        character(*), intent(in) :: name
        real, intent(in) :: x, y, size_px
        integer(int32), intent(in) :: c
        real, allocatable :: xy(:, :)
        integer, allocatable :: starts(:)
        integer :: n, k, j, drawn
        real :: q, t
        type(paint_cmd_t) :: cmd
        character(len=:), allocatable :: icons
        if (theme%kind == STYLE_CLASSIC .and. index(name, 'pan-') == 1) then
            call classic_arrow(list, name, x, y, size_px, c)
            return
        end if
        icons = icon_theme_name()
        ! an icon classic's set lacks comes from Fluent, in classic's ink
        if (len(icons) > 0 .and. icons /= FLUENT) then
            if (len(icon_theme_lookup(icons, name, nint(size_px), drawn)) == 0) icons = FLUENT
        end if
        if (len(icons) > 0) then
            if (len(icon_theme_lookup(icons, name, nint(size_px), drawn)) > 0) then
                cmd%kind = PAINT_ICON
                cmd%x = real(nint(x))
                cmd%y = real(nint(y))
                cmd%w = real(nint(size_px))
                cmd%h = cmd%w
                cmd%size = cmd%w
                cmd%fill = c
                cmd%face = merge(1, 0, c == theme%disabled)
                call list%add(cmd, icons // achar(10) // name)
                return
            end if
        end if
        call icon_polylines(icon_path(name), xy, starts, n)
        q = size_px / 24.0
        t = max(1.0, 1.75 * q)
        do k = 1, n
            do j = starts(k), starts(k + 1) - 2
                call line(list, x + xy(1, j) * q, y + xy(2, j) * q, x + xy(1, j + 1) * q, &
                    y + xy(2, j + 1) * q, t, c)
            end do
            ! A dot: a segment of no length still shows a round cap.
            if (starts(k + 1) - starts(k) == 1) then
                j = starts(k)
                call line(list, x + xy(1, j) * q, y + xy(2, j) * q, x + xy(1, j) * q + 0.01, &
                    y + xy(2, j) * q, t, c)
            end if
        end do
    end subroutine icon_at

    real function icon_px(text_size)
        !! Pixels of an icon beside text of `text_size` (see ui_theme_t%icon).
        real, intent(in) :: text_size
        if (theme%icon > 0.0) then
            icon_px = real(nint(theme%icon * s))
        else
            icon_px = real(nint(1.25 * text_size * s))
        end if
    end function icon_px

    subroutine classic_arrow(list, name, x, y, size_px, c)
        !! Windows 95's arrow of combo boxes, spin buttons and scroll bars: a
        !! solid triangle 7 pixels wide and 4 deep (Marlett), centred.
        type(paint_list_t), intent(inout) :: list
        character(*), intent(in) :: name
        real, intent(in) :: x, y, size_px
        integer(int32), intent(in) :: c
        real :: cx, cy
        integer :: i
        cx = real(nint(x + 0.5 * size_px))
        cy = real(nint(y + 0.5 * size_px))
        do i = 0, 3
            select case (name)
            case ('pan-down')
                call rect(list, cx - (3 - i) * u - u, cy + (i - 2) * u, (7 - 2 * i) * u, u, c)
            case ('pan-up')
                call rect(list, cx - (3 - i) * u - u, cy + (1 - i) * u, (7 - 2 * i) * u, u, c)
            case ('pan-end')
                call rect(list, cx + (i - 2) * u, cy - (3 - i) * u - u, u, (7 - 2 * i) * u, c)
            case default
                call rect(list, cx + (1 - i) * u, cy - (3 - i) * u - u, u, (7 - 2 * i) * u, c)
            end select
        end do
    end subroutine classic_arrow

    function icon_theme_name() result(name)
        !! The icon theme of the look: Chicago95 in classic, Fluent System
        !! Icons in the others; FORTUI_ICON_THEME names another, "none" none.
        character(len=:), allocatable :: name
        character(len=:), allocatable, save :: chosen
        character(len=128) :: v
        integer :: st
        if (.not. allocated(chosen)) then
            call get_environment_variable('FORTUI_ICON_THEME', v, status=st)
            chosen = ''
            if (st == 0) chosen = trim(v)
        end if
        if (chosen == 'none') then
            name = ''
        else if (len(chosen) > 0) then
            name = chosen
        else if (theme%kind == STYLE_CLASSIC) then
            name = 'Chicago95'
        else
            name = FLUENT
        end if
    end function icon_theme_name

    integer(int32) function button_ink(node) result(ink)
        type(ui_node_t), intent(in) :: node
        ink = theme%on_surface
        if (node%emphasis == UI_EMPHASIS_PRIMARY .and. theme%kind /= STYLE_CLASSIC) ink = theme%on_primary
        if (node%disabled) ink = theme%disabled
    end function button_ink

    subroutine symbol_button(list, node)
        !! Buttons with a symbol before the label, drop-down fields (label, then
        !! a chevron at the right) and buttons whose label starts at the left.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        type(ui_node_t) :: plain
        real :: x, y, w, h, is, gap, tw, sx, pad
        integer :: weight
        integer(int32) :: ink
        character(len=:), allocatable :: str
        plain = node
        plain%kind = UI_BUTTON
        plain%text = ''
        if (node%kind == UI_SELECT) plain%emphasis = UI_EMPHASIS_NORMAL
        if (theme%kind == STYLE_CLASSIC) then
            call classic_button(list, plain)
        else
            call fluent_button(list, plain)
        end if
        call node_box(node, x, y, w, h)
        weight = style_weight(ROLE_LABEL)
        if (node%kind == UI_SELECT) weight = style_weight(1)
        ink = button_ink(plain)
        pad = real(nint(ui_pad() * s))
        is = 0.0
        ! an icon no taller than its button (a number field's step arrows)
        if (allocated(node%icon)) is = min(icon_px(node%text_size), max(real(nint(8.0 * s)), h - 4.0 * u))
        gap = real(nint(6.0 * s))
        if (is <= 0.0 .and. node%kind /= UI_SELECT) gap = 0.0
        str = trim(node%text)
        if (node%kind == UI_SELECT) then
            is = real(nint(1.25 * node%text_size * s))
            str = text_fit(str, node%text_size, (w - 2.0 * pad - is - gap) / s, weight)
            call label(list, str, x + pad, y, h, node%text_size, weight, ink)
            call icon_at(list, node%icon, x + w - pad - is, y + real(floor(0.5 * (h - is))), is, ink)
            return
        end if
        if (node%ellipsis) str = text_fit(str, node%text_size, (w - 2.0 * pad - is - gap) / s, weight)
        tw = 0.0
        if (len(str) > 0) tw = text_width(str, node%text_size, weight) * s
        if (aligned_start(node)) then
            sx = x + pad
            if (node%look == 'fui-grid-head-number') then
                ! Over the numbers, its arrow before it.
                sx = x + w - pad - real(nint(tw))
                if (is > 0.0) call icon_at(list, node%icon, sx - gap - is, y + real(floor(0.5 * (h - is))), is, ink)
                is = 0.0
            end if
            if (len(str) > 0) call label(list, str, sx, y, h, node%text_size, weight, ink)
            if (is > 0.0) call icon_at(list, node%icon, sx + tw + gap, &
                y + real(floor(0.5 * (h - is))), is, ink)
            return
        end if
        if (len(str) == 0) gap = 0.0
        sx = x + real(floor(0.5 * (w - is - gap - tw)))
        if (is > 0.0) call icon_at(list, node%icon, sx, y + real(floor(0.5 * (h - is))), is, ink)
        if (len(str) > 0) call label(list, str, sx + is + gap, y, h, node%text_size, weight, ink)
    end subroutine symbol_button

    subroutine paint_menu_title(list, node)
        !! A menu's title in its bar: Fluent tints it under the pointer and while
        !! its menu is open, classic sinks it while open and underlines the
        !! access key.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h
        integer :: weight
        integer(int32) :: ink
        call node_box(node, x, y, w, h)
        weight = style_weight(1)
        ink = theme%on_surface
        if (node%disabled) ink = theme%disabled
        if (theme%kind == STYLE_CLASSIC) then
            if (node%checked) call bevel(list, x, y + u, w, h - 2 * u, theme%shadow, theme%hilight, &
                theme%face, theme%face)
        else if (node%checked .or. node%hovered .and. .not. node%disabled) then
            call rect(list, x + 2 * s, y + 3 * s, w - 4 * s, h - 6 * s, tint(18), &
                radius=4 * s)
        end if
        call label(list, node%text, x, y, h, node%text_size, weight, ink, .true., w)
        if (theme%kind == STYLE_CLASSIC) call access_underline(list, node, &
            x + real(floor(0.5 * (w - text_width(node%text, node%text_size, weight) * s))), y, h, weight, ink)
    end subroutine paint_menu_title

    subroutine paint_menu_item(list, node)
        !! A menu item: a column for its check mark or symbol, the label, the
        !! shortcut at the right. Highlighted, Fluent tints it with rounded
        !! corners, classic fills it with the selection colour.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, col, is, pad, sw
        integer :: weight
        integer(int32) :: ink, muted
        logical :: lit
        call node_box(node, x, y, w, h)
        weight = style_weight(1)
        lit = node%focused
        ink = theme%on_surface
        muted = theme%on_surface_muted
        pad = real(nint(ui_pad() * s))
        if (theme%kind == STYLE_CLASSIC) then
            muted = ink
            if (lit) then
                call rect(list, x, y, w, h, theme%selection)
                ink = theme%on_selection
                muted = ink
                if (node%disabled) ink = theme%shadow
            end if
        else if (lit) then
            call rect(list, x, y, w, h, theme%hilight, radius=4 * s)
        end if
        if (node%disabled .and. theme%kind /= STYLE_CLASSIC) then
            ink = theme%disabled
            muted = ink
        end if
        is = real(nint(1.0 * node%text_size * s))
        if (theme%icon > 0.0) is = icon_px(node%text_size)
        col = pad + max(is, real(nint(1.25 * node%text_size * s))) + real(nint(8 * s))
        if (node%toggle .and. node%checked) then
            call icon_at(list, 'object-select', x + pad, y + real(floor(0.5 * (h - is))), is, ink)
        else if (allocated(node%icon)) then
            call icon_at(list, node%icon, x + pad, y + real(floor(0.5 * (h - is))), is, ink)
        end if
        if (node%disabled .and. theme%kind == STYLE_CLASSIC .and. .not. lit) then
            call etched_text(list, node%text, x + col, y, h, node%text_size, weight, .false., 0.0)
        else
            call label(list, node%text, x + col, y, h, node%text_size, weight, ink)
        end if
        if (theme%kind == STYLE_CLASSIC) call access_underline(list, node, x + col, y, h, weight, ink)
        if (allocated(node%body)) then
            if (len(node%body) > 0) then
                sw = text_width(node%body, node%text_size, weight) * s
                call label(list, node%body, x + w - pad - sw, y, h, node%text_size, weight, muted)
            end if
        end if
    end subroutine paint_menu_item

    subroutine paint_tree_item(list, node)
        !! An item of a tree: indented by its depth, an arrow before items with
        !! children (right closed, down open), the selected item filled.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, ind, is
        integer(int32) :: ink
        call node_box(node, x, y, w, h)
        ink = theme%on_surface
        if (node%checked) then
            if (theme%kind == STYLE_CLASSIC) then
                call rect(list, x, y, w, h, theme%selection)
                ink = theme%on_selection
            else
                call rect(list, x, y, w, h, with_alpha(theme%primary, 40), radius=4 * s)
                call rect(list, x, y + 6 * s, 3 * s, h - 12 * s, theme%primary, radius=1.5 * s)
            end if
        else if (node%focused .and. theme%kind /= STYLE_CLASSIC) then
            call rect(list, x, y, w, h, tint(18), radius=4 * s)
        end if
        ind = real(nint((16.0 * (node%value - 1.0) + 4.0) * s))
        is = real(nint(0.9 * node%text_size * s))
        if (node%toggle) call icon_at(list, trim(merge('pan-down', 'pan-end ', node%active)), &
            x + ind, y + real(floor(0.5 * (h - is))), is, ink)
        call label(list, text_fit(node%text, node%text_size, (w - ind - 20 * s) / s, style_weight(1)), &
            x + ind + real(nint(20 * s)), y, h, node%text_size, style_weight(1), ink)
    end subroutine paint_tree_item

    subroutine access_underline(list, node, x, y, h, weight, ink)
        !! The line under a label's access key, the label starting at x.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real, intent(in) :: x, y, h
        integer, intent(in) :: weight
        integer(int32), intent(in) :: ink
        real :: x0, cw, lh, base
        integer :: k, n
        k = node%caret
        if (k < 1 .or. k > len(node%text)) return
        n = 1
        if (iachar(node%text(k:k)) >= 192) n = 2
        if (iachar(node%text(k:k)) >= 224) n = 3
        x0 = 0.0
        if (k > 1) x0 = text_width(node%text(1:k - 1), node%text_size, weight) * s
        cw = text_width(node%text(k:min(len(node%text), k + n - 1)), node%text_size, weight) * s
        lh = real(nint(text_line_height(node%text_size) * s))
        base = y + real(floor(0.5 * (h - lh))) + real(nint(0.85 * lh))
        call rect(list, x + x0, base, cw, u, ink)
    end subroutine access_underline

    subroutine tool_button_paint(list, node)
        !! A toolbar button. Classic as Windows 95 toolbars: flat on the face,
        !! a thin raised edge under the pointer, sunken while pressed, sunken
        !! over a white dither while latched. Fluent: a subtle button.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        type(ui_node_t) :: plain
        real :: x, y, w, h, d, is, tw, gap
        integer(int32) :: ink
        integer :: weight
        call node_box(node, x, y, w, h)
        d = 0.0
        ink = theme%on_surface
        if (node%disabled) ink = theme%disabled
        if (theme%kind == STYLE_CLASSIC) then
            if (node%toggle .and. node%checked) then
                if (.not. (node%active .and. node%hovered)) call rect(list, x + u, y + u, w - 2 * u, &
                    h - 2 * u, theme%hilight, stroke=theme%face, pattern=PATTERN_CHECKER)
                call thin_edge(theme%shadow, theme%hilight)
                d = u
            else if (node%active .and. node%hovered .and. .not. node%disabled) then
                call thin_edge(theme%shadow, theme%hilight)
                d = u
            else if (node%hovered .and. .not. node%disabled) then
                call thin_edge(theme%hilight, theme%shadow)
            end if
        else
            plain = node
            plain%text = ''
            plain%emphasis = UI_EMPHASIS_QUIET
            call fluent_button(list, plain)
            ink = button_ink(plain)
        end if
        weight = style_weight(ROLE_LABEL)
        if (allocated(node%icon)) then
            is = icon_px(node%text_size)
            tw = 0.0
            gap = 0.0
            if (len_trim(node%text) > 0) then
                tw = text_width(trim(node%text), node%text_size, weight) * s
                gap = real(nint(6.0 * s))
            end if
            call icon_at(list, node%icon, real(nint(x + 0.5 * (w - is - gap - tw))) + d, &
                y + real(floor(0.5 * (h - is))) + d, is, ink)
            if (tw > 0.0) call label(list, trim(node%text), x + real(nint(0.5 * (w - is - gap - tw))) + is + gap &
                + d, y + d, h, node%text_size, weight, ink)
        else if (node%disabled .and. theme%kind == STYLE_CLASSIC) then
            call etched_text(list, trim(node%text), x, y, h, node%text_size, weight, .true., w)
        else
            call label(list, trim(node%text), x + d, y + d, h, node%text_size, weight, ink, .true., w)
        end if
    contains
        subroutine thin_edge(tl, br)
            integer(int32), intent(in) :: tl, br
            call rect(list, x, y, w - u, u, tl)
            call rect(list, x, y, u, h - u, tl)
            call rect(list, x, y + h - u, w, u, br)
            call rect(list, x + w - u, y, u, h, br)
        end subroutine thin_edge
    end subroutine tool_button_paint

    subroutine paint_separator(list, node)
        !! Fluent: a hairline; classic: an etched groove. Upright between tool
        !! buttons.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, my, mx
        call node_box(node, x, y, w, h)
        if (node%look == 'fui-tool') then
            mx = x + real(floor(0.5 * w))
            if (theme%kind == STYLE_CLASSIC) then
                call rect(list, mx - u, y + u, u, h - 2 * u, theme%shadow)
                call rect(list, mx, y + u, u, h - 2 * u, theme%hilight)
            else
                call rect(list, mx, y + 4 * s, max(1.0, real(nint(s))), h - 8 * s, theme%outline_variant)
            end if
            return
        end if
        my = y + real(floor(0.5 * h))
        if (theme%kind == STYLE_CLASSIC) then
            call rect(list, x + u, my - u, w - 2 * u, u, theme%shadow)
            call rect(list, x + u, my, w - 2 * u, u, theme%hilight)
        else
            call rect(list, x - 4 * s, my, w + 8 * s, max(1.0, real(nint(s))), theme%outline_variant)
        end if
    end subroutine paint_separator

    subroutine paint_chip(list, node)
        !! A rounded label: badges tinted by their tone, chips outlined, filled
        !! when selected.
        type(paint_list_t), intent(inout) :: list
        type(ui_node_t), intent(in) :: node
        real :: x, y, w, h, is, gap, tw, sx
        integer :: weight
        integer(int32) :: fill, stroke, ink
        if (node%toggle .and. theme%kind == STYLE_CLASSIC) then
            ! Windows 95 knows no chips: a button that stays pressed.
            call symbol_button(list, node)
            return
        end if
        call node_box(node, x, y, w, h)
        weight = style_weight(node%style)
        ink = tone_colour(node%tone)
        if (node%fill /= 0) then
            ! A person: white initials on their colour, in a circle.
            fill = node%fill
            stroke = 0
            ink = int(z'FFFFFFFF', int32)
        else if (.not. node%toggle) then
            fill = with_alpha(ink, 36)
            if (node%tone == UI_TONE_NORMAL) fill = theme%surface_high
            stroke = 0
        else if (node%checked) then
            fill = with_alpha(theme%primary, 48)
            stroke = theme%primary
            ink = theme%on_surface
        else
            fill = 0
            if (node%hovered) fill = tint(18)
            stroke = theme%outline_variant
        end if
        if (node%disabled) ink = theme%disabled
        if (fill /= 0 .or. stroke /= 0) call rect(list, x, y, w, h, fill, radius=0.5 * h, &
            border=merge(1.0 * s, 0.0, stroke /= 0), stroke=stroke)
        is = 0.0
        gap = 0.0
        if (allocated(node%icon)) then
            is = icon_px(node%text_size)
            gap = real(nint(6.0 * s))
        end if
        tw = text_width(trim(node%text), node%text_size, weight) * s
        sx = x + real(floor(0.5 * (w - is - gap - tw)))
        if (is > 0.0) call icon_at(list, node%icon, sx, y + real(floor(0.5 * (h - is))), is, ink)
        call label(list, trim(node%text), sx + is + gap, y, h, node%text_size, weight, ink)
        if (node%focused .and. .not. node%disabled) call fluent_focus(list, x, y, w, h, 0.5 * h)
    end subroutine paint_chip

    subroutine scroll_bars(list, frame, layer)
        !! The bar of every scroll container of the layer that holds more than
        !! it shows.
        type(paint_list_t), intent(inout) :: list
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: layer
        integer :: i
        real :: x, y, w, h, sw
        do i = 1, frame%box_count
            associate(b => frame%boxes(i))
                if (b%kind /= KIND_SCROLL .or. box_layer(frame, i) /= layer) cycle
                if (b%content <= b%viewport + 0.5 .or. b%viewport <= 0.0) cycle
                x = px(b%bounds(1))
                y = px(b%bounds(2))
                w = px(b%bounds(1) + b%bounds(3)) - x
                h = px(b%bounds(2) + b%bounds(4)) - y
                sw = real(nint(theme%scrollbar_width * s))
                call scroll_bar(list, x + w - sw, y, sw, h, b%viewport, b%content, b%offset, .false.)
            end associate
        end do
    end subroutine scroll_bars

    pure integer function box_layer(frame, box) result(layer)
        !! What a container floats in: 0 the page, 1 a popup, 2 a dialog.
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: box
        integer :: i
        layer = 0
        i = box
        do while (i > 0 .and. layer == 0)
            if (frame%boxes(i)%kind == KIND_DIALOG) layer = 2
            if (frame%boxes(i)%kind == KIND_POPUP .or. frame%boxes(i)%kind == KIND_TOASTS) layer = 1
            i = frame%boxes(i)%parent
        end do
    end function box_layer

end module fortui_paint
