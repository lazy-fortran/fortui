module fortui_tui
    !! Terminal platform + renderer backend on fortui_tb.
    !! Logical cells follow the measured pixel aspect, with 8x16 as the fallback.
    !!
    !! Canvas layers are rasterized in Fortran (fortui_raster) and realized either
    !! as braille cells (2x4 dots per cell, per-cell colour; any UTF-8 terminal,
    !! also through ssh and tmux) or as pixels with the kitty graphics protocol.
    !! Capabilities are detected in-band (queries answered by the terminal, which
    !! works over ssh) and can be set explicitly:
    !!
    !!   FORTUI_TUI_GRAPHICS = auto | braille | kitty | sixel (sixel: unsupported)
    !!   FORTUI_TUI_COLOR    = auto | truecolor | 256
    !!
    !! An explicit choice the backend cannot honour fails `init` with a reason; an
    !! automatic choice is reported by `describe` (e.g. "256 colours: no truecolor
    !! reply"), never silently assumed.
    use iso_c_binding, only: c_int, c_int8_t, c_int32_t
    use iso_fortran_env, only: int32, int64
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_TEXT, UI_BUTTON, UI_LINK, UI_SLIDER, UI_MENU_ITEM, UI_SEPARATOR, UI_PROGRESS, &
        UI_CHECKBOX, UI_TAB, UI_CANVAS, UI_SCROLL_TEXT, UI_TEXT_INPUT, UI_TEXT_AREA, UI_LIST_BOX, UI_CAPTION, UI_GROUP, &
        UI_CHIP, UI_ICON, UI_SELECT, ui_node_shown, &
        UI_HEADING, UI_TITLE, ui_scroll_padding, UI_EMPHASIS_PRIMARY, UI_TONE_NORMAL, &
        UI_TONE_POSITIVE, UI_TONE_NEGATIVE, UI_TONE_MUTED, UI_TONE_ACCENT, UI_TONE_LINK, &
        UI_TONE_ATTENTION, UI_TONE_STRONG, UI_TONE_KEYWORD, UI_TONE_HUNK, LAYER_CELLS, &
        CELL_BOLD, CELL_UNDERLINE, CELL_ITALIC, CELL_CONT
    use fortui_input, only: input_state_t, input_update_pointer, input_scroll, &
        input_set_key, input_type_text, input_key_press, MOD_CTRL, MOD_ALT, MOD_SHIFT, KEY_NONE, &
        KEY_ENTER, KEY_ESCAPE, KEY_TAB, &
        KEY_BACKSPACE, KEY_DELETE, KEY_HOME, KEY_END, KEY_ARROW_LEFT, KEY_ARROW_RIGHT, &
        KEY_ARROW_UP, KEY_ARROW_DOWN, KEY_PAGE_UP, KEY_PAGE_DOWN, KEY_INSERT, KEY_SPACE, KEY_F1
    use fortui_text, only: utf8_decode, utf8_encode, utf8_length, text_use_cell_metrics
    use fortui_error, only: report_error
    use fortui_layout, only: KIND_DIALOG, KIND_TOASTS
    use fortui_backend, only: ui_backend_t, ui_backend_caps_t
    use fortui_net_transport, only: net_transport_t
    use fortui_net_system, only: system_transport
    use iso_c_binding, only: c_null_funptr, c_funptr, c_funloc
    use fortui_canvas, only: canvas_store_t, canvas_layer_t
    use fortui_raster, only: raster_t, raster_map_t, raster_resize, raster_canvas, &
        raster_braille, rgb_of_rgba, rgb_to_xterm256
    use fortui_kitty, only: kitty_encoder_t, kitty_encode_image, kitty_delete, base64_encode, &
        KITTY_QUERY
    use fortui_theme, only: tui_theme_requested
    use fortui_sixel, only: sixel_encode
    use fortstd_system, only: system_is_terminal
    use fortstd_terminal, only: terminal_size_t
    use fortui_tty, only: tty_write, tty_query, tty_size, tty_wake
    use fortui_tb, only: tb_event, tb_init, tb_shutdown, tb_width, tb_height, tb_clear, &
        tb_present, tb_hide_cursor, tb_set_cell, tb_peek_event, tb_poll_event, &
        tb_set_clear_attrs, tb_set_input_mode, tb_set_output_mode, TB_OK, TB_KEY_CTRL_C, &
        TB_KEY_BACKSPACE, TB_KEY_TAB, TB_KEY_SPACE, TB_KEY_ENTER, TB_KEY_ESC, TB_KEY_BACKSPACE2, &
        TB_KEY_INSERT, TB_KEY_DELETE, TB_KEY_HOME, TB_KEY_END, TB_KEY_PGUP, TB_KEY_PGDN, &
        TB_KEY_ARROW_UP, TB_KEY_ARROW_DOWN, TB_KEY_ARROW_LEFT, TB_KEY_ARROW_RIGHT, &
        TB_KEY_MOUSE_LEFT, TB_KEY_MOUSE_RIGHT, TB_KEY_MOUSE_MIDDLE, TB_KEY_MOUSE_RELEASE, &
        TB_KEY_MOUSE_WHEEL_UP, TB_KEY_MOUSE_WHEEL_DOWN, TB_MOD_MOTION, TB_MOD_ALT, TB_MOD_CTRL, &
        TB_MOD_SHIFT, TB_EVENT_KEY, &
        TB_EVENT_RESIZE, TB_EVENT_MOUSE, TB_INPUT_ESC, TB_INPUT_MOUSE, TB_OUTPUT_256, &
        TB_OUTPUT_TRUECOLOR, TB_BOLD, TB_HI_BLACK, TB_UNDERLINE, TB_ITALIC
    implicit none
    private

    real, parameter, public :: CELL_W_DP = 8.0
    real, parameter, public :: CELL_H_DP = 16.0

    integer, parameter, public :: TUI_COLOR_256 = 1, TUI_COLOR_TRUE = 2
    integer, parameter, public :: TUI_GRAPHICS_BRAILLE = 1, TUI_GRAPHICS_KITTY = 2, &
        TUI_GRAPHICS_SIXEL = 3

    ! Braille: a dot is set when its pixel differs from the canvas background by
    ! at least this much in some channel (0..255).
    integer, parameter :: DOT_THRESHOLD = 10
    ! Kitty images larger than this (pixels per side) are not sent.
    integer, parameter :: MAX_IMAGE_SIDE = 8192
    integer, parameter :: QUERY_TIMEOUT_MS = 1500


    ! Colours (0x00RRGGBB) of a terminal look; the 256-colour mode uses the
    ! nearest palette entries. Every cell gets an explicit colour, so the look
    ! does not depend on the terminal's default colours.
    type :: tui_palette_t
        integer :: panel, text, emph, band, on_band, cursor, on_cursor, field, on_field
        integer :: disabled, positive, negative, attention, dither
        ! The selected item of a list without the focus.
        integer :: selection
        integer :: code(9)
    end type tui_palette_t

    ! Light: white panels, blue titles and instructions, cyan buttons, fields
    ! and bands, a red cursor on the focused control.
    type(tui_palette_t), parameter :: PALETTE_LIGHT = tui_palette_t( &
        panel=int(z'FFFFFF'), text=int(z'000000'), emph=int(z'0057FF'), &
        band=int(z'00FFFF'), on_band=int(z'000000'), cursor=int(z'FF0050'), &
        on_cursor=int(z'FFFFFF'), field=int(z'00FFFF'), on_field=int(z'000000'), &
        disabled=int(z'808080'), positive=int(z'008000'), negative=int(z'D00040'), &
        attention=int(z'A06000'), dither=int(z'808080'), selection=int(z'D6E2F5'), &
        code=[int(z'0057FF'), int(z'A00000'), int(z'008000'), int(z'008080'), &
        int(z'800080'), int(z'806000'), int(z'008000'), int(z'D00040'), int(z'0057FF')])
    ! The same structure for dark terminals.
    type(tui_palette_t), parameter :: PALETTE_DARK = tui_palette_t( &
        panel=int(z'181C1F'), text=int(z'D8DEE6'), emph=int(z'6CB6FF'), &
        band=int(z'1F4E79'), on_band=int(z'FFFFFF'), cursor=int(z'D7303A'), &
        on_cursor=int(z'FFFFFF'), field=int(z'263238'), on_field=int(z'FFFFFF'), &
        disabled=int(z'707070'), positive=int(z'7FD18B'), negative=int(z'FF7B72'), &
        attention=int(z'E3B341'), dither=int(z'5A6570'), selection=int(z'2B3A4D'), &
        code=[int(z'FF7B72'), int(z'A5D6FF'), int(z'8B949E'), int(z'79C0FF'), &
        int(z'FFA657'), int(z'D2A8FF'), int(z'7FD18B'), int(z'FF7B72'), int(z'6CB6FF')])

    character(len=*), parameter :: ESC = achar(27)


    type, public :: tui_replies_t
        !! Capabilities a terminal reported in reply to the init queries.
        logical :: kitty_graphics = .false.
        logical :: truecolor = .false.
        logical :: pixel_mouse = .false.
        logical :: device_attributes = .false.
        ! The device attributes list 4: sixel graphics.
        logical :: sixel = .false.
        ! Background colour (OSC 11 reply) as 0x00RRGGBB, -1 when unknown.
        integer :: background = -1
        integer :: cell_px_w = 0
        integer :: cell_px_h = 0
    end type tui_replies_t

    type :: tui_canvas_t
        !! Realization of one canvas node (keyed by node id).
        character(len=96) :: id = ""
        logical :: seen = .false.
        logical :: pending = .false.
        integer :: image_id = 0
        logical :: placed = .false.
        integer :: cx = 0, cy = 0, cols = 0, rows = 0
        integer(int32) :: background = 0
        integer, allocatable :: signature(:)
        type(raster_t) :: raster = raster_t()
        integer, allocatable :: glyph(:)
        integer(int32), allocatable :: fg(:)
    end type tui_canvas_t

    type, extends(ui_backend_t), public :: tui_backend_t
        type(tui_palette_t) :: pal = PALETTE_LIGHT
        ! Rows the function key line takes at the bottom.
        integer :: band_rows = 1
        !! Terminal backend: widgets as cells, canvases as braille or pixels.
        logical :: active = .false.
        logical :: quit_requested = .false.
        logical :: draw_failed = .false.
        integer :: cols = 0
        integer :: rows = 0
        integer :: color_mode = TUI_COLOR_256
        integer :: graphics = TUI_GRAPHICS_BRAILLE
        logical :: pixel_mouse = .false.
        integer :: cell_px_w = 0
        integer :: cell_px_h = 0
        real :: cell_width = CELL_W_DP
        character(len=96) :: color_note = ""
        character(len=96) :: graphics_note = ""
        type(tui_canvas_t), allocatable :: canvases(:)
        integer :: next_image = 0
        type(kitty_encoder_t) :: kitty = kitty_encoder_t()
        !! Measurements of the last canvas realization (milliseconds, bytes).
        real :: raster_ms = 0.0
        real :: encode_ms = 0.0
        real :: raster_ms_total = 0.0
        real :: encode_ms_total = 0.0
        real :: raster_ms_max = 0.0
        real :: encode_ms_max = 0.0
        integer :: rasters = 0
        integer :: images_sent = 0
        integer(int64) :: image_bytes = 0
        ! the text put on the clipboard last: terminals give the clipboard
        ! back only as a paste, so the application's own copy is kept here
        character(len=:), allocatable :: clip
    contains
        procedure :: name => tui_name
        procedure :: describe => tui_describe
        procedure :: init => tui_init
        procedure :: shutdown => tui_shutdown
        procedure :: poll => tui_poll
        procedure :: present => tui_present
        procedure :: should_close => tui_should_close
        procedure :: install_text_metrics => tui_metrics
        procedure :: capabilities => tui_caps
        procedure :: clipboard_set => tui_clipboard_set
        procedure :: clipboard_get => tui_clipboard_get
        procedure :: set_title => tui_set_title
        procedure :: network => tui_network
        procedure :: waker => tui_waker
        procedure :: suspend => tui_suspend
        procedure :: resume => tui_resume
    end type tui_backend_t

    public :: tui_ctrl_c_quits
    public :: tui_is_available, tui_map_key, tui_ctrl_letter, tui_mods, tui_parse_replies, tui_cell_to_logical
    public :: tui_pixel_to_logical, tui_canvas_map, tui_node_row

contains

    function tui_name(self) result(name)
        class(tui_backend_t), intent(in) :: self
        character(len=:), allocatable :: name
        name = "tui"
    end function tui_name

    function tui_describe(self) result(text)
        !! Realization choices, e.g. "tui: kitty pixels, truecolor, pixel mouse".
        class(tui_backend_t), intent(in) :: self
        character(len=:), allocatable :: text

        text = "tui: " // trim(self%graphics_note) // ", " // trim(self%color_note)
        if (self%pixel_mouse) then
            text = text // ", pixel mouse"
        else
            text = text // ", cell mouse"
        end if
    end function tui_describe

    pure subroutine tui_cell_to_logical(col, row, x, y, cell_width)
        !! Logical position of a pointer reported as a terminal cell: its centre.
        integer, intent(in) :: col, row
        real, intent(out) :: x, y
        real, intent(in), optional :: cell_width
        real :: cw

        cw = CELL_W_DP
        if (present(cell_width)) cw = cell_width
        x = (real(col) + 0.5) * cw
        y = (real(row) + 0.5) * CELL_H_DP
    end subroutine tui_cell_to_logical

    pure subroutine tui_pixel_to_logical(px, py, cell_px_w, cell_px_h, x, y, cell_width)
        !! Logical position of a pointer reported in pixels (SGR-pixel mode 1016).
        integer, intent(in) :: px, py, cell_px_w, cell_px_h
        real, intent(out) :: x, y
        real, intent(in), optional :: cell_width
        real :: cw

        cw = CELL_W_DP
        if (present(cell_width)) cw = cell_width
        x = (real(px) + 0.5) * cw / real(max(1, cell_px_w))
        y = (real(py) + 0.5) * CELL_H_DP / real(max(1, cell_px_h))
    end subroutine tui_pixel_to_logical

    pure function tui_canvas_map(col, row, dots_x, dots_y, cell_width) result(map)
        !! Raster mapping for a canvas whose top-left cell is (col, row) with
        !! dots_x x dots_y raster pixels per cell (2x4 braille, cell pixels kitty).
        integer, intent(in) :: col, row, dots_x, dots_y
        type(raster_map_t) :: map
        real, intent(in), optional :: cell_width
        real :: cw

        cw = CELL_W_DP
        if (present(cell_width)) cw = cell_width
        map%origin_x = real(col) * cw
        map%origin_y = real(row) * CELL_H_DP
        map%scale_x = real(dots_x) / cw
        map%scale_y = real(dots_y) / CELL_H_DP
    end function tui_canvas_map

    pure function tui_parse_replies(reply) result(r)
        !! Capabilities in the terminal's replies to the init queries: kitty graphics
        !! (`ESC _G i=31;OK`), cell size (`CSI 6;h;w t`), SGR-pixel mouse
        !! (DECRPM `CSI ? 1016;1|2 $ y`), truecolor (DECRQSS reply echoing
        !! 38;2;1;2;3 or 38:2::1:2:3, or XTGETTCAP knowing `RGB`) and device
        !! attributes (`CSI ? ... c`).
        character(*), intent(in) :: reply
        type(tui_replies_t) :: r
        integer :: p, q, v(3), nv

        r%kitty_graphics = index(reply, ESC // "_Gi=31;OK") > 0
        p = index(reply, ESC // "[6;")
        if (p > 0) then
            call read_numbers(reply, p + 2, "t", v, nv)
            if (nv == 3) then
                r%cell_px_h = v(2)
                r%cell_px_w = v(3)
            end if
        end if
        r%pixel_mouse = index(reply, ESC // "[?1016;1$y") > 0 .or. &
            index(reply, ESC // "[?1016;2$y") > 0
        p = index(reply, ESC // "P1$r")
        if (p > 0) then
            q = index(reply(p:), ESC // "\")
            if (q > 0) r%truecolor = index(reply(p:p + q), "2;1;2;3") > 0 .or. &
                index(reply(p:p + q), ":1:2:3") > 0
        end if
        ! XTGETTCAP: the terminfo capability RGB is known.
        if (index(reply, ESC // "P1+r524742") > 0) r%truecolor = .true.
        ! OSC 11: the background as rgb:RRRR/GGGG/BBBB (or 2 hex digits each).
        p = index(reply, ESC // "]11;rgb:")
        if (p > 0) r%background = xcolor(reply(p + 9:))
        p = index(reply, ESC // "[?")
        do while (p > 0)
            q = p + 3
            do while (q <= len(reply))
                if (verify(reply(q:q), "0123456789;") /= 0) exit
                q = q + 1
            end do
            if (q <= len(reply)) then
                if (reply(q:q) == "c") then
                    r%device_attributes = .true.
                    if (index(";" // reply(p + 3:q - 1) // ";", ";4;") > 0) r%sixel = .true.
                end if
            end if
            if (q > len(reply)) exit
            p = index(reply(q:), ESC // "[?")
            if (p > 0) p = p + q - 1
        end do
    end function tui_parse_replies

    pure subroutine read_numbers(s, start, final, v, nv)
        !! Up to three ';'-separated integers from s(start:) ending at `final`.
        character(*), intent(in) :: s
        integer, intent(in) :: start
        character, intent(in) :: final
        integer, intent(out) :: v(3), nv
        integer :: i, d

        v = 0
        nv = 0
        i = start
        do while (i <= len(s))
            d = index("0123456789", s(i:i)) - 1
            if (d >= 0) then
                if (nv == 0) nv = 1
                v(nv) = 10 * v(nv) + d
            else if (s(i:i) == ";") then
                if (nv >= 3) then
                    nv = 0
                    return
                end if
                nv = nv + 1
            else if (s(i:i) == final) then
                return
            else
                nv = 0
                return
            end if
            i = i + 1
        end do
        nv = 0
    end subroutine read_numbers

    logical function tui_init(self)
        !! The terminal decides the window size; the requested size is ignored.
        class(tui_backend_t), intent(inout) :: self
        character(len=32) :: want_graphics, want_color
        character(len=:), allocatable :: query
        type(tui_replies_t) :: replies
        logical :: in_tmux, colorterm
        integer :: status
        integer(c_int) :: mode

        tui_init = .false.
        if (.not. tui_is_available()) then
            call report_error("fortui_tui", "init", "no terminal (TERM unset or headless)")
            return
        end if
        want_graphics = env_lower("FORTUI_TUI_GRAPHICS", "auto")
        want_color = env_lower("FORTUI_TUI_COLOR", "auto")
        select case (trim(want_graphics))
        case ("auto", "braille", "kitty", "sixel")
        case default
            call report_error("fortui_tui", "init", "FORTUI_TUI_GRAPHICS='" // &
                trim(want_graphics) // "' is not one of auto, braille, kitty, sixel")
            return
        end select
        select case (trim(want_color))
        case ("auto", "truecolor", "24bit", "256")
        case default
            call report_error("fortui_tui", "init", "FORTUI_TUI_COLOR='" // &
                trim(want_color) // "' is not one of auto, truecolor, 256")
            return
        end select
        in_tmux = len_trim(env_lower("TMUX", "")) > 0
        if (trim(want_graphics) == "kitty" .and. in_tmux) then
            call report_error("fortui_tui", "init", "kitty graphics are not supported " // &
                "inside tmux (no image placement passthrough); use braille")
            return
        end if

        status = tb_init()
        if (status /= TB_OK) then
            call report_error("fortui_tui", "init", "no terminal to draw on (/dev/tty)")
            return
        end if
        self%active = .true.

        ! In-band queries, terminated by a device-attributes request that every
        ! terminal answers.
        query = ESC // "[16t" // ESC // "[?1016$p" // ESC // "]11;?" // ESC // "\"
        if (trim(want_graphics) == "auto" .and. .not. in_tmux) query = KITTY_QUERY // query
        colorterm = env_lower("COLORTERM", "") == "truecolor" .or. &
            env_lower("COLORTERM", "") == "24bit"
        if (trim(want_color) == "auto" .and. .not. colorterm) query = query // ESC // &
            "[38;2;1;2;3m" // ESC // "P$qm" // ESC // "\" // ESC // "[0m" // ESC // &
            "P+q524742" // ESC // "\"
        replies = query_terminal(query // ESC // "[c")

        select case (trim(want_color))
        case ("truecolor", "24bit")
            self%color_mode = TUI_COLOR_TRUE
            self%color_note = "truecolor (FORTUI_TUI_COLOR)"
        case ("256")
            self%color_mode = TUI_COLOR_256
            self%color_note = "256 colours (FORTUI_TUI_COLOR)"
        case default
            if (colorterm) then
                self%color_mode = TUI_COLOR_TRUE
                self%color_note = "truecolor (COLORTERM)"
            else if (replies%truecolor) then
                self%color_mode = TUI_COLOR_TRUE
                self%color_note = "truecolor (terminal reply)"
            else
                self%color_mode = TUI_COLOR_256
                self%color_note = "256 colours: no truecolor reply " // &
                    "(set FORTUI_TUI_COLOR=truecolor to force)"
            end if
        end select
        call update_cell_pixels(self, replies)
        select case (trim(want_graphics))
        case ("braille")
            self%graphics = TUI_GRAPHICS_BRAILLE
            self%graphics_note = "braille (FORTUI_TUI_GRAPHICS)"
        case ("kitty")
            self%graphics = TUI_GRAPHICS_KITTY
            self%graphics_note = "kitty pixels (FORTUI_TUI_GRAPHICS)"
        case ("sixel")
            self%graphics = TUI_GRAPHICS_SIXEL
            self%graphics_note = "sixel pixels (FORTUI_TUI_GRAPHICS)"
        case default
            if (replies%kitty_graphics .and. self%cell_px_w > 0 .and. &
                self%cell_px_h > 0) then
                self%graphics = TUI_GRAPHICS_KITTY
                self%graphics_note = "kitty pixels (terminal reply)"
            else if (replies%sixel .and. self%cell_px_w > 0 .and. self%cell_px_h > 0) then
                ! Also inside tmux, which keeps sixel images with its panes.
                self%graphics = TUI_GRAPHICS_SIXEL
                self%graphics_note = "sixel pixels (terminal reply)"
            else
                self%graphics = TUI_GRAPHICS_BRAILLE
                if (in_tmux) then
                    self%graphics_note = "braille (inside tmux)"
                else if (.not. replies%device_attributes) then
                    self%graphics_note = "braille (terminal did not answer queries)"
                else
                    self%graphics_note = "braille (no kitty or sixel graphics reply)"
                end if
            end if
        end select
        if (self%graphics /= TUI_GRAPHICS_BRAILLE .and. &
            (self%cell_px_w <= 0 .or. self%cell_px_h <= 0)) then
            call report_error("fortui_tui", "init", "kitty graphics need the cell " // &
                "size in pixels, which the terminal did not report")
            call tui_shutdown(self)
            return
        end if
        self%pixel_mouse = replies%pixel_mouse .and. self%cell_px_w > 0 .and. &
            self%cell_px_h > 0

        self%pal = PALETTE_LIGHT
        select case (tui_theme_requested())
        case ("dark")
            self%pal = PALETTE_DARK
        case ("light")
            continue
        case default
            ! Follow the terminal: dark palette on a dark background.
            if (dark_background(replies%background)) self%pal = PALETTE_DARK
        end select
        mode = TB_OUTPUT_256
        if (self%color_mode == TUI_COLOR_TRUE) mode = TB_OUTPUT_TRUECOLOR
        if (tb_set_output_mode(mode) < 0 .or. &
            tb_set_input_mode(TB_INPUT_ESC + TB_INPUT_MOUSE) < 0 .or. &
            tb_hide_cursor() /= TB_OK .or. &
            tb_set_clear_attrs(int(colour(self, self%pal%text), c_int32_t), &
            int(colour(self, self%pal%panel), c_int32_t)) /= TB_OK) then
            call report_error("fortui_tui", "init", "terminal setup failed")
            call tui_shutdown(self)
            return
        end if
        ! Hover (any-motion tracking) and, when supported, pixel mouse positions.
        call tty_send(ESC // "[?1003h")
        if (self%pixel_mouse) call tty_send(ESC // "[?1016h")
        self%quit_requested = .false.
        tui_init = .true.
    end function tui_init

    logical function dark_background(rgb)
        !! The terminal's background is dark (from its OSC 11 reply, else from
        !! COLORFGBG "fg;bg" with a background colour below 7 or 8).
        integer, intent(in) :: rgb
        character(len=32) :: v
        integer :: n, st, semi, idx, ios
        real :: luma
        dark_background = .false.
        if (rgb >= 0) then
            luma = 0.2126 * real(iand(ishft(rgb, -16), 255)) + 0.7152 * &
                real(iand(ishft(rgb, -8), 255)) + 0.0722 * real(iand(rgb, 255))
            dark_background = luma < 128.0
            return
        end if
        call get_environment_variable("COLORFGBG", v, n, st)
        if (st /= 0 .or. n == 0) return
        semi = index(v, ";", back=.true.)
        read (v(semi + 1:n), *, iostat=ios) idx
        if (ios == 0) dark_background = idx < 7 .or. idx == 8
    end function dark_background

    pure integer function xcolor(spec) result(rgb)
        !! "RRRR/GGGG/BBBB..." (1 to 4 hex digits per channel) to 0x00RRGGBB.
        character(*), intent(in) :: spec
        integer :: k, a, b, v, ch, d, n
        rgb = -1
        a = 1
        v = 0
        do ch = 1, 3
            b = a
            n = 0
            v = 0
            do while (b <= len(spec))
                d = index("0123456789abcdef", spec(b:b))
                if (d == 0) d = index("0123456789ABCDEF", spec(b:b))
                if (d == 0) exit
                if (n < 2) v = 16 * v + d - 1
                n = n + 1
                b = b + 1
            end do
            if (n == 0) return
            if (n == 1) v = 17 * v
            if (ch == 1) then
                k = v
            else
                k = 256 * k + v
            end if
            if (ch < 3) then
                if (b > len(spec)) return
                if (spec(b:b) /= "/") return
            end if
            a = b + 1
        end do
        rgb = k
    end function xcolor

    function query_terminal(query) result(replies)
        character(*), intent(in) :: query
        type(tui_replies_t) :: replies
        replies = tui_parse_replies(tty_query(query, QUERY_TIMEOUT_MS))
    end function query_terminal

    subroutine update_cell_pixels(self, replies)
        !! Cell size in pixels: TIOCGWINSZ when it reports pixels, else the CSI 16t
        !! reply, else the previous value (resize without pixel information).
        type(tui_backend_t), intent(inout) :: self
        type(tui_replies_t), intent(in) :: replies
        type(terminal_size_t) :: size

        if (replies%cell_px_w > 0 .and. replies%cell_px_h > 0) then
            self%cell_px_w = replies%cell_px_w
            self%cell_px_h = replies%cell_px_h
        end if
        if (.not. tty_size(size)) return
        if (min(size%columns, size%rows) > 0 .and. size%width >= size%columns .and. &
            size%height >= size%rows) then
            self%cell_px_w = size%width / size%columns
            self%cell_px_h = size%height / size%rows
        end if
    end subroutine update_cell_pixels

    subroutine tty_send(s)
        character(*), intent(in) :: s
        if (.not. tty_write(s)) &
            call report_error("fortui_tui", "tty", "writing to the terminal failed")
    end subroutine tty_send

    function env_lower(name, default) result(value)
        character(*), intent(in) :: name, default
        character(len=:), allocatable :: value
        character(len=256) :: buf
        integer :: status, i, code

        call get_environment_variable(name, buf, status=status)
        if (status /= 0 .or. len_trim(buf) == 0) then
            value = default
            return
        end if
        do i = 1, len_trim(buf)
            code = iachar(buf(i:i))
            if (code >= iachar('A') .and. code <= iachar('Z')) buf(i:i) = achar(code + 32)
        end do
        value = trim(buf)
    end function env_lower

    subroutine tui_shutdown(self)
        class(tui_backend_t), intent(inout) :: self
        integer :: i

        if (.not. self%active) return
        if (allocated(self%canvases)) then
            do i = 1, size(self%canvases)
                if (self%canvases(i)%placed) &
                    call tty_send(kitty_delete(self%canvases(i)%image_id))
            end do
            deallocate(self%canvases)
        end if
        if (self%pixel_mouse) call tty_send(ESC // "[?1016l")
        call tty_send(ESC // "[?1003l")
        if (tb_shutdown() /= TB_OK) &
            call report_error("fortui_tui", "shutdown", "restoring the terminal failed")
        self%active = .false.
        call write_stats(self)
    end subroutine tui_shutdown

    function tui_waker(self) result(fn)
        !! Any thread wakes the terminal's wait.
        class(tui_backend_t), intent(in) :: self
        type(c_funptr) :: fn
        fn = c_null_funptr
        if (self%active) fn = c_funloc(tty_wake)
    end function tui_waker

    subroutine tui_suspend(self)
        !! The terminal as it was before init, for another program.
        class(tui_backend_t), intent(inout) :: self
        call tui_shutdown(self)
    end subroutine tui_suspend

    logical function tui_resume(self) result(ok)
        !! Raw mode and the alternate screen again; the next frame redraws all.
        class(tui_backend_t), intent(inout) :: self
        ok = self%active
        if (ok) return
        ok = tui_init(self)
    end function tui_resume

    subroutine write_stats(self)
        !! With FORTUI_TUI_STATS=file, append the canvas realization measurements.
        type(tui_backend_t), intent(in) :: self
        character(len=512) :: path
        integer :: status, u

        call get_environment_variable("FORTUI_TUI_STATS", path, status=status)
        if (status /= 0 .or. len_trim(path) == 0) return
        open(newunit=u, file=trim(path), position="append", action="write", &
            iostat=status)
        if (status /= 0) return
        write(u, '(a,a,a,i0,a,i0,a,f0.3,a,f0.3,a,i0,a,f0.3,a,f0.3,a,f0.1,a,i0,a,i0)') &
            "describe='", trim(tui_describe(self)), "' presents=", self%presents, &
            " rasters=", self%rasters, " raster_ms_mean=", &
            self%raster_ms_total / real(max(1, self%rasters)), " raster_ms_max=", &
            self%raster_ms_max, " images=", self%images_sent, " encode_ms_mean=", &
            self%encode_ms_total / real(max(1, self%images_sent)), " encode_ms_max=", &
            self%encode_ms_max, " image_kib_mean=", &
            real(self%image_bytes) / 1024.0 / real(max(1, self%images_sent)), &
            " cell_px=", self%cell_px_w, "x", self%cell_px_h
        close(u)
    end subroutine write_stats

    subroutine tui_poll(self, input, wait)
        !! Terminal events; with `wait`, block until one arrives (keys, mouse, resize).
        !! A mouse release ends the batch so that each click gets its own frame.
        class(tui_backend_t), intent(inout) :: self
        type(input_state_t), intent(inout) :: input
        logical, intent(in) :: wait
        type(tb_event) :: event
        integer :: status
        logical :: stop

        if (.not. self%active) return
        call report_size(self, input)
        stop = .false.
        if (wait) then
            self%waits = self%waits + 1
            if (self%wake_in >= 0.0) then
                ! A timer is due: wait for input at most until then.
                status = tb_peek_event(event, int(ceiling(1000.0 * self%wake_in), c_int))
            else
                status = tb_poll_event(event)
            end if
            if (status == TB_OK) call process_event(self, input, event, stop)
        end if
        do while (.not. stop)
            status = tb_peek_event(event, 0_c_int)
            if (status /= TB_OK) exit
            call process_event(self, input, event, stop)
        end do
    end subroutine tui_poll

    subroutine report_size(self, input)
        type(tui_backend_t), intent(inout) :: self
        type(input_state_t), intent(inout) :: input
        integer :: w, h

        w = max(1, nint(real(tb_width()) * self%cell_width))
        ! The bottom row is the function key line.
        h = max(1, nint(real(max(1, tb_height() - self%band_rows)) * CELL_H_DP))
        if (w /= input%width .or. h /= input%height) input%resized = .true.
        input%width = w
        input%height = h
        input%scale = 1.0
        if (self%pixel_mouse) then
            input%pointer_slop = 0.5 * CELL_H_DP / real(max(1, self%cell_px_h))
        else
            input%pointer_slop = 0.5 * CELL_H_DP
        end if
    end subroutine report_size

    subroutine process_event(self, input, event, stop)
        type(tui_backend_t), intent(inout) :: self
        type(input_state_t), intent(inout) :: input
        type(tb_event), intent(in) :: event
        logical, intent(inout) :: stop
        integer :: key, mods
        logical :: motion, is_ctrl_c
        real :: px, py
        type(tui_replies_t) :: none

        key = iand(int(event%key), 65535)
        select case (int(event%type))
        case (TB_EVENT_KEY)
            mods = tui_mods(int(event%mod))
            is_ctrl_c = key == TB_KEY_CTRL_C .or. (event%ch == iachar("c") .and. mods == MOD_CTRL)
            if (is_ctrl_c .and. tui_ctrl_c_quits(input)) self%quit_requested = .true.
            if (event%ch > 0 .and. mods /= 0) then
                call input_key_press(input, KEY_NONE, int(event%ch), mods)
            else if (event%ch > 0) then
                ! Space is typed text and also the activation key.
                if (event%ch == 32) call input_set_key(input, KEY_SPACE)
                call input_type_text(input, utf8_encode(int(event%ch)))
            else if (tui_ctrl_letter(key) > 0) then
                call input_key_press(input, KEY_NONE, tui_ctrl_letter(key), MOD_CTRL)
            else if (mods /= 0) then
                call input_key_press(input, tui_map_key(key), 0, mods, widgets=.true.)
            else
                call input_set_key(input, tui_map_key(key))
            end if
        case (TB_EVENT_RESIZE)
            call update_cell_pixels(self, none)
            call self%install_text_metrics()
            call report_size(self, input)
            input%resized = .true.
        case (TB_EVENT_MOUSE)
            if (self%pixel_mouse) then
                call tui_pixel_to_logical(int(event%x), int(event%y), self%cell_px_w, &
                    self%cell_px_h, px, py, self%cell_width)
            else
                call tui_cell_to_logical(int(event%x), int(event%y), px, py, self%cell_width)
            end if
            motion = iand(int(event%mod), TB_MOD_MOTION) /= 0
            select case (key)
            case (TB_KEY_MOUSE_LEFT)
                if (motion .and. input%pointer_down) then
                    call input_update_pointer(input, px, py, .true.)
                else
                    call input_update_pointer(input, px, py, .true., .true.)
                end if
            case (TB_KEY_MOUSE_RELEASE)
                ! Without a button, motion reports arrive as releases (hover).
                if (motion) then
                    call input_update_pointer(input, px, py, .false.)
                else
                    call input_update_pointer(input, px, py, .false.)
                    stop = .true.
                end if
            case (TB_KEY_MOUSE_WHEEL_UP)
                call input_update_pointer(input, px, py, (input%pointer_down))
                call input_scroll(input, 1)
            case (TB_KEY_MOUSE_WHEEL_DOWN)
                call input_update_pointer(input, px, py, (input%pointer_down))
                call input_scroll(input, -1)
            case (TB_KEY_MOUSE_RIGHT, TB_KEY_MOUSE_MIDDLE)
                call input_update_pointer(input, px, py, (input%pointer_down))
            end select
        end select
    end subroutine process_event

    pure integer function tui_mods(tb_mod) result(mods)
        !! MOD_* of a named key's modifiers as the terminal reported them.
        integer, intent(in) :: tb_mod
        mods = 0
        if (iand(tb_mod, TB_MOD_SHIFT) /= 0) mods = ior(mods, MOD_SHIFT)
        if (iand(tb_mod, TB_MOD_ALT) /= 0) mods = ior(mods, MOD_ALT)
        if (iand(tb_mod, TB_MOD_CTRL) /= 0) mods = ior(mods, MOD_CTRL)
    end function tui_mods

    pure integer function tui_ctrl_letter(tb_key) result(code)
        !! The letter of a Ctrl+letter key code, or 0: Ctrl+H, Ctrl+I
        !! and Ctrl+M are what terminals send for Backspace, Tab and Enter.
        integer, intent(in) :: tb_key
        code = 0
        if (tb_key < 1 .or. tb_key > 26) return
        if (tb_key == TB_KEY_BACKSPACE .or. tb_key == TB_KEY_TAB .or. &
            tb_key == TB_KEY_ENTER) return
        code = iachar('a') + tb_key - 1
    end function tui_ctrl_letter

    pure integer function tui_map_key(tb_key) result(key)
        !! Backend-neutral KEY_* for a fortui_tb key code (KEY_NONE if unnamed).
        integer, intent(in) :: tb_key
        select case (tb_key)
        case (TB_KEY_ENTER); key = KEY_ENTER
        case (TB_KEY_SPACE); key = KEY_SPACE
        case (TB_KEY_ESC); key = KEY_ESCAPE
        case (TB_KEY_TAB); key = KEY_TAB
        case (TB_KEY_BACKSPACE, TB_KEY_BACKSPACE2); key = KEY_BACKSPACE
        case (TB_KEY_DELETE); key = KEY_DELETE
        case (TB_KEY_INSERT); key = KEY_INSERT
        case (65535 - 11:65535); key = KEY_F1 + 65535 - tb_key
        case (TB_KEY_HOME); key = KEY_HOME
        case (TB_KEY_END); key = KEY_END
        case (TB_KEY_PGUP); key = KEY_PAGE_UP
        case (TB_KEY_PGDN); key = KEY_PAGE_DOWN
        case (TB_KEY_ARROW_UP); key = KEY_ARROW_UP
        case (TB_KEY_ARROW_DOWN); key = KEY_ARROW_DOWN
        case (TB_KEY_ARROW_LEFT); key = KEY_ARROW_LEFT
        case (TB_KEY_ARROW_RIGHT); key = KEY_ARROW_RIGHT
        case default; key = KEY_NONE
        end select
    end function tui_map_key

    subroutine tui_present(self, frame, store)
        class(tui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(canvas_store_t), intent(in), target :: store
        integer :: i, layer

        call self%canvas%realize_frame(store, frame)
        self%presents = self%presents + 1
        if (.not. self%active) return
        self%cols = int(tb_width())
        self%rows = int(tb_height())
        if (allocated(self%canvases)) self%canvases(:)%seen = .false.
        if (tb_clear() /= TB_OK) call draw_failure(self)
        ! The page, then what floats above it, then a modal dialog; nothing of
        ! a node a scroll container does not show wholly.
        do layer = 0, 2
            call draw_surfaces(self, frame, layer)
            do i = 1, frame%count
                if (frame%nodes(i)%layer /= layer) cycle
                associate(c => frame%nodes(i)%clip, n => frame%nodes(i))
                    if (c(3) >= 0.0) then
                        if (n%y < c(2) - 0.5 .or. n%y + n%height > c(2) + c(4) + 0.5) cycle
                    end if
                end associate
                if (frame%nodes(i)%kind == UI_CANVAS) then
                    call draw_canvas(self, frame, store, frame%nodes(i))
                else
                    call draw_node(self, frame%nodes(i))
                end if
            end do
        end do
        call draw_key_line(self, frame)
        if (tb_present() /= TB_OK) call draw_failure(self)
        if (self%graphics /= TUI_GRAPHICS_BRAILLE) call send_images(self)
    end subroutine tui_present

    pure integer function tui_node_row(node) result(y)
        !! The terminal row of a node's top. A control drawn on one row sits on
        !! the row of its middle: controls of different heights centred in one
        !! row (a symbol, a text, a button) share it.
        type(ui_node_t), intent(in) :: node
        y = max(0, nint(node%y / CELL_H_DP))
        select case (node%kind)
        case (UI_BUTTON, UI_CHECKBOX, UI_CHIP, UI_ICON, UI_SELECT, UI_TEXT_INPUT)
            if (node%height < 2.5 * CELL_H_DP) &
                y = max(0, int(floor((node%y + 0.5 * node%height) / CELL_H_DP)))
        case (UI_TEXT, UI_LINK)
            if (node%height < 1.5 * CELL_H_DP) &
                y = max(0, int(floor((node%y + 0.5 * node%height) / CELL_H_DP)))
        end select
    end function tui_node_row

    subroutine draw_surfaces(self, frame, layer)
        !! Notifications (layer 1) and a modal dialog (layer 2) get a frame
        !! around cleared cells, so the page under them does not show through.
        !! Menus keep the cells around them: they open on the row next to
        !! their owner.
        type(tui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: layer
        integer :: i, x0, y0, x1, y1
        logical :: surface
        type(ui_node_t) :: edge
        do i = 1, frame%box_count
            associate(b => frame%boxes(i)%bounds, kind => frame%boxes(i)%kind)
                surface = (layer == 1 .and. kind == KIND_TOASTS) .or. &
                    (layer == 2 .and. kind == KIND_DIALOG)
                if (.not. surface .or. b(3) <= 0.0 .or. b(4) <= 0.0) cycle
                x0 = max(0, int(floor(b(1) / self%cell_width)) - 1)
                y0 = max(0, int(floor(b(2) / CELL_H_DP)) - 1)
                x1 = min(self%cols - 1, int(ceiling((b(1) + b(3)) / self%cell_width)))
                y1 = min(self%rows - 1 - self%band_rows, int(ceiling((b(2) + b(4)) / CELL_H_DP)))
                if (x1 - x0 < 2 .or. y1 - y0 < 2) cycle
                call fill(self, x0, y0, x1 - x0 + 1, y1 - y0 + 1, colour(self, self%pal%panel))
                edge%text = ""
                call draw_group(self, edge, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
            end associate
        end do
    end subroutine draw_surfaces

    subroutine send_images(self)
        !! Transmit changed canvas images after the cells (cursor saved/restored)
        !! and delete images of removed canvases.
        type(tui_backend_t), intent(inout) :: self
        integer :: i
        integer(int64) :: t0, t1, rate
        character(len=32) :: move
        character(len=:), allocatable :: six

        if (.not. allocated(self%canvases)) return
        do i = 1, size(self%canvases)
            associate(c => self%canvases(i))
                if (len_trim(c%id) == 0) cycle
                if (.not. c%seen) then
                    if (c%placed .and. self%graphics == TUI_GRAPHICS_KITTY) &
                        call tty_send(kitty_delete(c%image_id))
                    c = tui_canvas_t()
                    cycle
                end if
                if (.not. c%pending) cycle
                c%pending = .false.
                if (c%raster%width <= 0 .or. c%raster%height <= 0) cycle
                call system_clock(t0, rate)
                write(move, '(a,i0,a,i0,a)') ESC // "7" // ESC // "[", c%cy + 1, ";", &
                    c%cx + 1, "H"
                if (self%graphics == TUI_GRAPHICS_SIXEL) then
                    ! Sixel images are pixels in the cells: no id, nothing to delete;
                    ! redrawn cells cover them.
                    call sixel_encode(c%raster%rgb, c%raster%width, c%raster%height, six)
                    call system_clock(t1)
                    self%encode_ms = real(t1 - t0) * 1000.0 / real(rate)
                    call tty_send(trim(move) // six // ESC // "8")
                    c%placed = .true.
                    self%images_sent = self%images_sent + 1
                    self%image_bytes = self%image_bytes + len(six)
                    cycle
                end if
                call kitty_encode_image(self%kitty, c%raster%rgb, c%raster%width, &
                    c%raster%height, c%image_id, c%cols, c%rows)
                call system_clock(t1)
                self%encode_ms = real(t1 - t0) * 1000.0 / real(rate)
                self%encode_ms_total = self%encode_ms_total + self%encode_ms
                self%encode_ms_max = max(self%encode_ms_max, self%encode_ms)
                call tty_send(trim(move) // self%kitty%out(1:self%kitty%out_len) // &
                    ESC // "8")
                c%placed = .true.
                self%images_sent = self%images_sent + 1
                self%image_bytes = self%image_bytes + self%kitty%out_len
            end associate
        end do
    end subroutine send_images

    integer function canvas_index(self, id) result(k)
        !! State of canvas `id`, created on first use.
        type(tui_backend_t), intent(inout) :: self
        character(*), intent(in) :: id
        type(tui_canvas_t), allocatable :: grown(:)
        integer :: i, free

        if (.not. allocated(self%canvases)) allocate(self%canvases(2))
        free = 0
        do i = 1, size(self%canvases)
            if (len_trim(self%canvases(i)%id) == 0) then
                if (free == 0) free = i
            else if (self%canvases(i)%id == id) then
                k = i
                return
            end if
        end do
        if (free == 0) then
            allocate(grown(2 * size(self%canvases)))
            grown(1:size(self%canvases)) = self%canvases
            free = size(self%canvases) + 1
            call move_alloc(grown, self%canvases)
        end if
        k = free
        self%next_image = self%next_image + 1
        self%canvases(k)%id = id
        self%canvases(k)%image_id = 7000 + self%next_image
    end function canvas_index

    subroutine canvas_signature(frame, node, cx, cy, cols, rows, dx, dy, sig, n)
        !! Everything the raster depends on: geometry, resolution, fill, view and the
        !! data versions of every layer.
        type(ui_frame_t), intent(in) :: frame
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: cx, cy, cols, rows, dx, dy
        integer, allocatable, intent(inout) :: sig(:)
        integer, intent(out) :: n
        integer :: j

        n = 10 + 6 * node%layer_count
        if (allocated(sig)) then
            if (size(sig) < n) deallocate(sig)
        end if
        if (.not. allocated(sig)) allocate(sig(n))
        sig(1:10) = [cx, cy, cols, rows, dx, dy, int(node%fill), &
            transfer(node%canvas_view%zoom, 0), transfer(node%canvas_view%pan_x, 0), &
            transfer(node%canvas_view%pan_y, 0)]
        do j = 1, node%layer_count
            associate(ref => frame%layers(node%layer_first + j - 1))
                sig(5 + 6 * j:10 + 6 * j) = [ref%slot, ref%serial, ref%version, &
                    ref%index_version, ref%vertex_version, ref%vertex_serial]
            end associate
        end do
    end subroutine canvas_signature

    subroutine draw_canvas(self, frame, store, node)
        !! Realize a canvas node: raster when anything it depends on changed, then
        !! braille cells (or background cells under a kitty image) and text labels.
        type(tui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(canvas_store_t), intent(in) :: store
        type(ui_node_t), intent(in) :: node
        integer, allocatable :: sig(:)
        type(raster_map_t) :: map
        integer :: k, cx, cy, cols, rows, dx, dy, n, nsig, i, j, bg
        logical :: changed
        integer(int64) :: t0, t1, rate

        cx = max(0, nint(node%x / self%cell_width))
        cy = max(0, nint(node%y / CELL_H_DP))
        cols = min(max(1, nint(node%width / self%cell_width)), self%cols - cx)
        rows = min(max(1, nint(node%height / CELL_H_DP)), self%rows - cy)
        if (cols <= 0 .or. rows <= 0) return
        do j = node%layer_first, node%layer_first + node%layer_count - 1
            if (frame%layers(j)%kind /= LAYER_CELLS) cycle
            call draw_cells(self, store%layers(frame%layers(j)%slot), node)
            return
        end do
        if (self%graphics /= TUI_GRAPHICS_BRAILLE) then
            dx = self%cell_px_w
            dy = self%cell_px_h
            if (cols * dx > MAX_IMAGE_SIDE .or. rows * dy > MAX_IMAGE_SIDE) return
        else
            dx = 2
            dy = 4
        end if
        k = canvas_index(self, trim(node%id))
        associate(c => self%canvases(k))
            c%seen = .true.
            call canvas_signature(frame, node, cx, cy, cols, rows, dx, dy, sig, nsig)
            changed = .not. allocated(c%signature)
            if (.not. changed) changed = size(c%signature) /= nsig
            if (.not. changed) changed = any(c%signature /= sig(1:nsig))
            if (changed) then
                call system_clock(t0, rate)
                c%cx = cx
                c%cy = cy
                c%cols = cols
                c%rows = rows
                c%signature = sig(1:nsig)
                call raster_resize(c%raster, cols * dx, rows * dy)
                map = tui_canvas_map(cx, cy, dx, dy, self%cell_width)
                ! Braille: large discs as one-dot rings, so overlaps stay readable.
                if (self%graphics == TUI_GRAPHICS_BRAILLE) map%outline = 1.0
                call raster_canvas(c%raster, store, frame, node, map)
                c%background = c%raster%background
                if (self%graphics == TUI_GRAPHICS_BRAILLE) then
                    n = cols * rows
                    if (allocated(c%glyph)) then
                        if (size(c%glyph) < n) deallocate(c%glyph, c%fg)
                    end if
                    if (.not. allocated(c%glyph)) allocate(c%glyph(n), c%fg(n))
                    call raster_braille(c%raster, cols, rows, DOT_THRESHOLD, .true., &
                        c%glyph, c%fg)
                else
                    c%pending = .true.
                end if
                call system_clock(t1)
                self%raster_ms = real(t1 - t0) * 1000.0 / real(rate)
                self%raster_ms_total = self%raster_ms_total + self%raster_ms
                self%raster_ms_max = max(self%raster_ms_max, self%raster_ms)
                self%rasters = self%rasters + 1
            end if
            bg = colour(self, c%background)
            do j = 0, rows - 1
                do i = 0, cols - 1
                    if (self%graphics == TUI_GRAPHICS_BRAILLE) then
                        call put_cell(self, cx + i, cy + j, c%glyph(i + j * cols + 1), &
                            colour(self, c%fg(i + j * cols + 1)), bg)
                    else
                        call put_cell(self, cx + i, cy + j, 32, bg, bg)
                    end if
                end do
            end do
            call draw_labels(self, frame, node, cx, cy, cols, rows, bg)
        end associate
    end subroutine draw_canvas

    subroutine draw_cells(self, l, node)
        !! A cell layer one terminal cell per cell (clipped to the canvas).
        type(tui_backend_t), intent(inout) :: self
        type(canvas_layer_t), intent(in) :: l
        type(ui_node_t), intent(in) :: node
        integer :: x0, y0, r, col, k, fg, bg, cx1, cy1

        if (.not. allocated(l%cp)) return
        x0 = nint((node%x + l%rect(1) * node%canvas_view%zoom + node%canvas_view%pan_x) &
            / self%cell_width)
        y0 = nint((node%y + l%rect(2) * node%canvas_view%zoom + node%canvas_view%pan_y) &
            / CELL_H_DP)
        cx1 = nint((node%x + node%width) / self%cell_width)
        cy1 = nint((node%y + node%height) / CELL_H_DP)
        do r = 0, min(l%rows, cy1 - y0) - 1
            do col = 0, min(l%cols, cx1 - x0) - 1
                k = r * l%cols + col + 1
                if (iand(l%attr(k), CELL_CONT) /= 0) cycle
                fg = colour(self, to_rgb(l%fg(k)))
                if (iand(l%attr(k), CELL_BOLD) /= 0) fg = fg + TB_BOLD
                if (iand(l%attr(k), CELL_UNDERLINE) /= 0) fg = fg + TB_UNDERLINE
                if (iand(l%attr(k), CELL_ITALIC) /= 0) fg = fg + TB_ITALIC
                if (iand(ishft(l%bg(k), -24), 255_int32) == 0) then
                    bg = colour(self, self%pal%panel)
                else
                    bg = colour(self, to_rgb(l%bg(k)))
                end if
                call put_cell(self, x0 + col, y0 + r, max(32, int(l%cp(k))), fg, bg)
            end do
        end do
    contains
        pure integer(int32) function to_rgb(rgba)
            integer(int32), intent(in) :: rgba
            to_rgb = ior(ior(ishft(iand(rgba, 255_int32), 16), &
                iand(rgba, 65280_int32)), iand(ishft(rgba, -16), 255_int32))
        end function to_rgb
    end subroutine draw_cells

    subroutine draw_labels(self, frame, node, cx, cy, cols, rows, bg)
        !! Canvas labels as text cells centred under their anchor, clipped to the
        !! canvas.
        type(tui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: cx, cy, cols, rows, bg
        integer :: j, n, col, row, pos, cp, nb, fg
        real :: sx, sy

        do j = node%label_first, node%label_first + node%label_count - 1
            associate(lab => frame%labels(j))
                if (.not. allocated(lab%text)) cycle
                sx = node%x + lab%x * node%canvas_view%zoom + node%canvas_view%pan_x
                sy = node%y + lab%y * node%canvas_view%zoom + node%canvas_view%pan_y
                n = utf8_length(lab%text)
                col = nint(sx / self%cell_width - 0.5 * real(n))
                row = int(floor((sy + 2.0) / CELL_H_DP))
                if (row < cy .or. row >= cy + rows) cycle
                fg = colour(self, rgb_of_rgba(lab%rgba))
                pos = 1
                do while (pos <= len(lab%text))
                    call utf8_decode(lab%text, pos, cp, nb)
                    pos = pos + nb
                    if (col >= cx .and. col < cx + cols) &
                        call put_cell(self, col, row, cp, fg, bg)
                    col = col + 1
                end do
            end associate
        end do
    end subroutine draw_labels

    integer function colour(self, rgb) result(attr)
        !! Cell attribute of a 0x00RRGGBB colour in the active output mode.
        type(tui_backend_t), intent(in) :: self
        integer(int32), intent(in) :: rgb
        integer :: idx

        if (self%color_mode == TUI_COLOR_TRUE) then
            attr = int(iand(rgb, 16777215_int32))
            if (attr == 0) attr = TB_HI_BLACK
        else
            idx = rgb_to_xterm256(rgb)
            attr = idx
            if (idx == 0) attr = TB_HI_BLACK
        end if
    end function colour

    subroutine draw_failure(self)
        type(tui_backend_t), intent(inout) :: self
        if (self%draw_failed) return
        self%draw_failed = .true.
        call report_error("fortui_tui", "present", "drawing to the terminal failed")
    end subroutine draw_failure

    logical function tui_should_close(self)
        class(tui_backend_t), intent(in) :: self
        tui_should_close = self%quit_requested
    end function tui_should_close

    subroutine tui_metrics(self)
        !! Every code point and text line occupies one terminal cell, whatever the
        !! text size (sizes and styles adapt to bold/colour, not to pixels).
        class(tui_backend_t), intent(inout) :: self
        self%cell_width = CELL_W_DP
        if (self%cell_px_w > 0 .and. self%cell_px_h > 0) &
            self%cell_width = CELL_H_DP * real(self%cell_px_w) / real(self%cell_px_h)
        call text_use_cell_metrics(self%cell_width, CELL_H_DP)
    end subroutine tui_metrics

    function tui_caps(self) result(caps)
        class(tui_backend_t), intent(in) :: self
        type(ui_backend_caps_t) :: caps
        caps%pointer = .true.
        caps%text_entry = .true.
        caps%event_waiting = .true.
        caps%canvas_layers = .true.
    end function tui_caps

    subroutine draw_node(self, node)
        !! One control in the terminal look: text on the panel, cyan push buttons
        !! and entry fields, check boxes, tabs on a band, sliders, scrolling text
        !! with a scroll bar, and the red cursor on the control with the focus.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer :: x, y, w, h, fg, bg, knob, i, lw
        real :: fraction
        character(len=:), allocatable :: label

        x = max(0, nint(node%x / self%cell_width))
        y = tui_node_row(node)
        w = max(1, nint(node%width / self%cell_width))
        h = max(1, nint(node%height / CELL_H_DP))
        associate(p => self%pal)
            select case (node%kind)
            case (UI_TEXT, UI_LINK)
                call draw_text_node(self, node, x, y, w)
            case (UI_BUTTON)
                fg = colour(self, p%on_band)
                bg = colour(self, p%band)
                if (node%emphasis == UI_EMPHASIS_PRIMARY) fg = fg + TB_BOLD
                if (node%hovered .or. node%active) fg = fg + TB_BOLD
                ! A latched toggle swaps the band's colours.
                if (node%toggle .and. node%checked) then
                    fg = colour(self, p%band) + TB_BOLD
                    bg = colour(self, p%on_band)
                end if
                if (node%focused .or. (node%active .and. node%hovered)) then
                    fg = colour(self, p%on_cursor) + TB_BOLD
                    bg = colour(self, p%cursor)
                end if
                if (node%disabled) then
                    fg = colour(self, p%disabled)
                    bg = colour(self, p%band)
                end if
                call fill(self, x, y, w, 1, bg)
                label = trim(node%text)
                if (allocated(node%glyph)) then
                    if (len(label) == 0) then
                        label = node%glyph
                    else
                        label = node%glyph // ' ' // label
                    end if
                end if
                lw = min(w - 2, utf8_length(label))
                call draw_string(self, x + max(1, (w - lw) / 2), y, label, fg, bg, max(0, w - 2), &
                    .true.)
            case (UI_MENU_ITEM)
                fg = colour(self, merge(p%disabled, p%on_band, node%disabled))
                bg = colour(self, p%band)
                if (node%focused .or. node%checked .and. node%look == 'fui-menubar') then
                    fg = colour(self, p%on_cursor) + TB_BOLD
                    bg = colour(self, p%cursor)
                end if
                call fill(self, x, y, w, 1, bg)
                label = trim(node%text)
                if (node%toggle) label = merge('* ', '  ', node%checked) // label
                call draw_string(self, x + 1, y, label, fg, bg, max(0, w - 2), .true.)
                if (allocated(node%body)) then
                    lw = utf8_length(node%body)
                    if (lw > 0 .and. lw + utf8_length(label) + 3 <= w) &
                        call draw_string(self, x + w - 1 - lw, y, node%body, fg, bg, lw, .false.)
                end if
            case (UI_GROUP)
                call draw_group(self, node, x, y, w, h)
            case (UI_SEPARATOR)
                fg = colour(self, p%disabled)
                bg = colour(self, p%band)
                do i = 0, w - 1
                    call put_cell(self, x + i, y, int(z'2500'), fg, bg)
                end do
            case (UI_CHECKBOX)
                ! "[X]" as text-mode programs draw check boxes: every terminal
                ! font has the characters, unlike the ballot box symbols.
                fg = colour(self, merge(p%disabled, p%text, node%disabled))
                bg = colour(self, p%panel)
                knob = merge(iachar("X"), 32, node%checked)
                if (node%focused .and. len_trim(node%text) == 0) then
                    fg = colour(self, p%on_cursor)
                    bg = colour(self, p%cursor)
                end if
                call put_cell(self, x, y, iachar("["), fg, bg)
                call put_cell(self, x + 1, y, knob, fg, bg)
                call put_cell(self, x + 2, y, iachar("]"), fg, bg)
                if (len_trim(node%text) > 0) then
                    if (node%focused) then
                        call draw_string(self, x + 4, y, trim(node%text), &
                            colour(self, p%on_cursor), colour(self, p%cursor), max(0, w - 3), &
                            .true.)
                    else
                        call draw_string(self, x + 4, y, trim(node%text), fg, bg, max(0, w - 3), &
                            .true.)
                    end if
                end if
            case (UI_TAB)
                if (node%checked) then
                    fg = colour(self, p%emph) + TB_BOLD
                    bg = colour(self, p%panel)
                else
                    fg = colour(self, p%on_band)
                    bg = colour(self, p%band)
                end if
                if (node%focused) then
                    fg = colour(self, p%on_cursor) + TB_BOLD
                    bg = colour(self, p%cursor)
                end if
                if (node%disabled) fg = colour(self, p%disabled)
                call fill(self, x, y, w, 1, bg)
                label = trim(node%text)
                lw = min(w, utf8_length(label))
                call draw_string(self, x + max(0, (w - lw) / 2), y, label, fg, bg, w, .true.)
            case (UI_PROGRESS)
                knob = nint(node%value * real(w))
                do i = 0, w - 1
                    call put_cell(self, x + i, y, merge(9608, 9617, i < knob), &
                        colour(self, merge(p%emph, p%dither, i < knob)), colour(self, p%panel))
                end do
            case (UI_SLIDER)
                if (node%max_value > node%min_value) then
                    fraction = (node%value - node%min_value) / (node%max_value - node%min_value)
                else
                    fraction = 0.0
                end if
                fraction = max(0.0, min(1.0, fraction))
                bg = colour(self, p%panel)
                knob = nint(fraction * real(max(0, w - 1)))
                do i = 0, w - 1
                    if (i < knob) then
                        call put_cell(self, x + i, y, 9473, colour(self, p%emph), bg)
                    else if (i > knob) then
                        call put_cell(self, x + i, y, 9472, colour(self, p%dither), bg)
                    end if
                end do
                if (node%focused) then
                    call put_cell(self, x + knob, y, 9608, colour(self, p%cursor), bg)
                else
                    call put_cell(self, x + knob, y, 9608, colour(self, merge(p%disabled, &
                        p%text, node%disabled)), bg)
                end if
            case (UI_SCROLL_TEXT, UI_LIST_BOX)
                call draw_scroll_text(self, node, x, y, w, h)
            case (UI_TEXT_INPUT, UI_TEXT_AREA)
                call draw_field(self, ui_node_shown(node), x, y, w, h)
            case (UI_ICON)
                if (allocated(node%glyph)) call draw_string(self, x, y, node%glyph, &
                    tone_attr(self, node%tone), colour(self, p%panel), w, .false.)
            case (UI_CHIP, UI_SELECT)
                ! "(label)" for chips and badges, "[label ▾]" for a drop-down.
                fg = tone_attr(self, node%tone)
                bg = colour(self, p%panel)
                if (node%kind == UI_SELECT .or. (node%toggle .and. node%checked)) then
                    fg = colour(self, p%on_band)
                    bg = colour(self, p%band)
                end if
                if (node%focused) then
                    fg = colour(self, p%on_cursor) + TB_BOLD
                    bg = colour(self, p%cursor)
                end if
                call fill(self, x, y, w, 1, bg)
                if (node%kind == UI_SELECT) then
                    label = '[' // trim(node%text)
                    call draw_string(self, x, y, label, fg, bg, max(0, w - 2), .true.)
                    call draw_string(self, x + w - 2, y, '▾]', fg, bg, 2, .false.)
                else
                    label = '(' // trim(node%text) // ')'
                    call draw_string(self, x, y, label, fg, bg, w, .true.)
                end if
            end select
        end associate
    end subroutine draw_node

    subroutine draw_text_node(self, node, x, y, w)
        !! Body text on the panel; titles, headings and instructions (captions) in
        !! the emphasis colour; links underlined; tone runs for code and diffs.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: x, y, w
        integer :: fg, bg, k, first, last, col
        character(len=:), allocatable :: str

        bg = colour(self, self%pal%panel)
        fg = tone_attr(self, node%tone)
        if (node%tone == UI_TONE_NORMAL .and. (node%style == UI_HEADING .or. &
            node%style == UI_TITLE .or. node%style == UI_CAPTION)) fg = colour(self, self%pal%emph)
        if (node%style == UI_HEADING .or. node%style == UI_TITLE) fg = fg + TB_BOLD
        if (node%kind == UI_LINK) fg = colour(self, self%pal%emph) + TB_UNDERLINE
        if (node%focused .and. node%kind == UI_LINK) then
            fg = colour(self, self%pal%on_cursor)
            bg = colour(self, self%pal%cursor)
        end if
        if (node%disabled) fg = colour(self, self%pal%disabled)
        str = trim(node%text)
        if (node%line_count > 1) then
            do k = 1, node%line_count
                call draw_string(self, x, y + k - 1, str(node%lines(k)%first:node%lines(k)%last), fg, bg, w, .false.)
            end do
            return
        end if
        if (allocated(node%run_end) .and. .not. node%ellipsis) then
            first = 1
            col = 0
            do k = 1, size(node%run_end)
                last = min(len(str), node%run_end(k))
                if (last >= first .and. col < w) then
                    call draw_string(self, x + col, y, str(first:last), &
                        tone_attr(self, node%run_tone(k)), bg, w - col, .false.)
                    col = col + utf8_length(str(first:last))
                end if
                first = last + 1
            end do
            if (first <= len(str) .and. col < w) call draw_string(self, x + col, y, &
                str(first:), fg, bg, w - col, .false.)
        else
            call draw_string(self, x, y, str, fg, bg, w, node%ellipsis)
        end if
    end subroutine draw_text_node

    integer function tone_attr(self, tone) result(attr)
        type(tui_backend_t), intent(in) :: self
        integer, intent(in) :: tone
        associate(p => self%pal)
            select case (tone)
            case (UI_TONE_POSITIVE); attr = colour(self, p%positive)
            case (UI_TONE_NEGATIVE); attr = colour(self, p%negative)
            case (UI_TONE_MUTED); attr = colour(self, p%disabled)
            case (UI_TONE_ACCENT, UI_TONE_LINK); attr = colour(self, p%emph)
            case (UI_TONE_ATTENTION); attr = colour(self, p%attention) + TB_BOLD
            case (UI_TONE_STRONG); attr = colour(self, p%text) + TB_BOLD
            case (UI_TONE_KEYWORD:UI_TONE_HUNK)
                attr = colour(self, p%code(tone - UI_TONE_KEYWORD + 1))
            case default; attr = colour(self, p%text)
            end select
        end associate
    end function tone_attr

    subroutine fill(self, x, y, w, h, bg)
        type(tui_backend_t), intent(inout) :: self
        integer, intent(in) :: x, y, w, h, bg
        integer :: i, j
        do j = 0, h - 1
            do i = 0, w - 1
                call put_cell(self, x + i, y + j, 32, bg, bg)
            end do
        end do
    end subroutine fill

    subroutine draw_field(self, node, x, y, w, h)
        !! Entry field (one line) or text area: cyan field emphasis, placeholder in
        !! grey, the caret as a reversed cell, scrolled so the caret shows.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: x, y, w, h
        integer :: fg, bg, row, first, last, top, caret_line, caret_col, i, shift
        integer :: line_start

        fg = colour(self, merge(self%pal%disabled, self%pal%on_field, node%disabled))
        bg = colour(self, self%pal%field)
        call fill(self, x, y, w, h, bg)
        if (.not. allocated(node%body)) return
        if (len(node%body) == 0) then
            if (.not. node%focused) call draw_string(self, x + 1, y, trim(node%text), &
                colour(self, self%pal%disabled), bg, max(0, w - 2), .true.)
            if (node%focused) call put_cell(self, x + 1, y, 32, bg, fg)
            return
        end if
        caret_line = 0
        line_start = 1
        do i = 1, min(node%caret, len(node%body))
            if (node%body(i:i) == new_line('a')) then
                caret_line = caret_line + 1
                line_start = i + 1
            end if
        end do
        caret_col = 0
        if (node%caret >= line_start) caret_col = utf8_length(node%body(line_start:node%caret))
        shift = min(caret_col, max(nint(node%scroll_x / CELL_W_DP), caret_col - (w - 3)))
        top = min(caret_line, max(nint(node%scroll / CELL_H_DP), caret_line - h + 1))
        first = 1
        row = -top
        do
            last = index(node%body(first:), new_line('a'))
            if (last == 0) then
                last = len(node%body)
            else
                last = first + last - 2
            end if
            if (row >= h) exit
            if (row >= 0 .and. last >= first) call draw_from(self, x + 1, y + row, &
                node%body(first:last), merge(shift, 0, row + top == caret_line), fg, bg, &
                max(0, w - 2))
            if (row >= 0 .and. node%focused) call draw_selected(first, last, merge(shift, 0, row + top == caret_line))
            if (last >= len(node%body)) exit
            first = last + 2
            row = row + 1
            if (first > len(node%body)) exit
        end do
        if (node%focused .and. caret_line - top < h) call put_cell(self, &
            x + 1 + caret_col - shift, y + caret_line - top, caret_char(node%body, node%caret), &
            bg, fg)
    contains
        subroutine draw_selected(first, last, skip)
            !! What is selected of a line, in the colours of a chosen row.
            integer, intent(in) :: first, last, skip
            integer :: a, b, column
            a = max(first, min(node%mark, node%caret) + 1)
            b = min(last, max(node%mark, node%caret))
            if (b < a) return
            column = utf8_length(node%body(first:a - 1)) - skip
            call draw_from(self, x + 1 + max(0, column), y + row, node%body(a:b), max(0, -column), &
                colour(self, self%pal%on_cursor), colour(self, self%pal%cursor), max(0, w - 2 - max(0, column)))
        end subroutine draw_selected
    end subroutine draw_field

    integer function caret_char(body, caret) result(cp)
        !! The character under the caret (a space at the end of a line).
        character(*), intent(in) :: body
        integer, intent(in) :: caret
        integer :: nb
        cp = 32
        if (caret + 1 > len(body)) return
        if (body(caret + 1:caret + 1) == new_line('a')) return
        call utf8_decode(body, caret + 1, cp, nb)
    end function caret_char

    subroutine draw_from(self, x, y, value, skip, fg, bg, limit)
        !! `value` without its first `skip` code points.
        type(tui_backend_t), intent(inout) :: self
        integer, intent(in) :: x, y, skip, fg, bg, limit
        character(*), intent(in) :: value
        integer :: pos, cp, nb, k
        pos = 1
        do k = 1, skip
            if (pos > len(value)) return
            call utf8_decode(value, pos, cp, nb)
            pos = pos + nb
        end do
        if (pos <= len(value)) call draw_string(self, x, y, value(pos:), fg, bg, limit, .false.)
    end subroutine draw_from

    subroutine draw_scroll_text(self, node, x, y, w, h)
        !! Wrapped lines on the panel; when they do not fit, a scroll bar in the
        !! last column: arrows, a dithered track and the thumb.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: x, y, w, h
        integer :: i, row, fg, bg, tw, th, ty
        real :: total, max_scroll

        fg = colour(self, self%pal%text)
        bg = colour(self, self%pal%panel)
        if (.not. allocated(node%body) .or. .not. allocated(node%lines)) return
        total = node%content_height + 2.0 * ui_scroll_padding()
        tw = w
        if (total > node%height .and. h >= 3) tw = w - 1
        do i = 1, node%line_count
            row = nint((ui_scroll_padding() + node%lines(i)%y - node%scroll) / CELL_H_DP)
            if (row < 0) cycle
            if (row >= h) exit
            fg = colour(self, self%pal%text)
            bg = colour(self, self%pal%panel)
            if (node%kind == UI_LIST_BOX .and. i == nint(node%value)) then
                if (node%focused) then
                    fg = colour(self, self%pal%on_cursor)
                    bg = colour(self, self%pal%cursor)
                else
                    bg = colour(self, self%pal%selection)
                end if
                call fill(self, x, y + row, tw, 1, bg)
            end if
            if (node%lines(i)%last < node%lines(i)%first) cycle
            if (allocated(node%run_end) .and. .not. (node%kind == UI_LIST_BOX .and. &
                i == nint(node%value) .and. node%focused)) then
                call draw_line_runs(self, node, node%lines(i)%first, node%lines(i)%last, &
                    x, y + row, bg, tw)
            else
                call draw_string(self, x, y + row, &
                    node%body(node%lines(i)%first:node%lines(i)%last), fg, bg, tw, .false.)
            end if
        end do
        if (tw == w) return
        max_scroll = max(1.0, total - node%height)
        call put_cell(self, x + w - 1, y, 9650, fg, bg)
        call put_cell(self, x + w - 1, y + h - 1, 9660, fg, bg)
        th = max(1, nint(real(h - 2) * node%height / total))
        ty = y + 1 + nint(node%scroll / max_scroll * real(h - 2 - th))
        do row = y + 1, y + h - 2
            if (row >= ty .and. row < ty + th) then
                call put_cell(self, x + w - 1, row, 9608, fg, bg)
            else
                call put_cell(self, x + w - 1, row, 9617, colour(self, self%pal%dither), bg)
            end if
        end do
    end subroutine draw_scroll_text

    subroutine draw_group(self, node, x, y, w, h)
        !! A frame of line-drawing characters with the title in its top edge;
        !! in the emphasis colour while the focus is inside.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: x, y, w, h
        integer :: fg, bg, i, tfg
        if (w < 2 .or. h < 2) return
        bg = colour(self, self%pal%panel)
        fg = colour(self, self%pal%disabled)
        tfg = colour(self, self%pal%text)
        if (node%focused) then
            fg = colour(self, self%pal%emph)
            tfg = colour(self, self%pal%emph) + TB_BOLD
        end if
        call put_cell(self, x, y, int(z'250C'), fg, bg)
        call put_cell(self, x + w - 1, y, int(z'2510'), fg, bg)
        call put_cell(self, x, y + h - 1, int(z'2514'), fg, bg)
        call put_cell(self, x + w - 1, y + h - 1, int(z'2518'), fg, bg)
        do i = x + 1, x + w - 2
            call put_cell(self, i, y, int(z'2500'), fg, bg)
            call put_cell(self, i, y + h - 1, int(z'2500'), fg, bg)
        end do
        do i = y + 1, y + h - 2
            call put_cell(self, x, i, int(z'2502'), fg, bg)
            call put_cell(self, x + w - 1, i, int(z'2502'), fg, bg)
        end do
        if (w > 4 .and. len_trim(node%text) > 0) call draw_string(self, x + 1, y, &
            " " // trim(node%text) // " ", tfg, bg, w - 2, .true.)
    end subroutine draw_group

    subroutine draw_line_runs(self, node, first, last, x, y, bg, limit)
        !! Bytes `first` to `last` of the body in the tones of the runs over them.
        type(tui_backend_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: first, last, x, y, bg, limit
        integer :: r, a, b, col
        a = first
        col = 0
        do r = 1, size(node%run_end)
            if (node%run_end(r) < a) cycle
            b = min(node%run_end(r), last)
            if (b >= a .and. col < limit) then
                call draw_string(self, x + col, y, node%body(a:b), &
                    tone_attr(self, node%run_tone(r)), bg, limit - col, .false.)
                col = col + utf8_length(node%body(a:b))
            end if
            a = b + 1
            if (a > last) exit
        end do
    end subroutine draw_line_runs

    subroutine draw_key_line(self, frame)
        !! The function key line: the shortcuts the application named this
        !! frame ("Ctrl+S=Save  Esc=Cancel") on the cyan band at the bottom.
        type(tui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer :: y, col, k, fg, bg
        character(len=:), allocatable :: item

        if (self%band_rows < 1) return
        y = self%rows - 1
        fg = colour(self, self%pal%on_band)
        bg = colour(self, self%pal%band)
        call fill(self, 0, y, self%cols, 1, bg)
        col = 1
        do k = 1, frame%hint_count
            item = key_name(trim(frame%hint_keys(k))) // "=" // trim(frame%hint_labels(k))
            if (col + utf8_length(item) > self%cols) exit
            call draw_string(self, col, y, item, fg, bg, self%cols - col, .false.)
            col = col + utf8_length(item) + 2
        end do
    end subroutine draw_key_line

    function key_name(chord) result(name)
        !! "ctrl+s" -> "Ctrl+S", "mod+shift+p" -> "Ctrl+Shift+P", "Escape" -> "Esc",
        !! "p" -> "p", "P" -> "P".
        character(*), intent(in) :: chord
        character(len=:), allocatable :: name, part
        integer :: a, b
        name = ""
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
            select case (part)
            case ("mod", "ctrl"); part = "Ctrl"
            case ("shift"); part = "Shift"
            case ("alt"); part = "Alt"
            case ("meta"); part = "Meta"
            case ("Escape", "escape"); part = "Esc"
            case default
                ! A letter alone is the character typed ("p" is not "P"); after
                ! a modifier it names the key, written as on the keycap.
                if (len(part) == 1 .and. len(name) > 0) then
                    if (part >= "a" .and. part <= "z") part = achar(iachar(part) - 32)
                end if
            end select
            if (len(name) > 0) name = name // "+"
            name = name // part
        end do
    end function key_name

    subroutine draw_string(self, x, y, value, fg, bg, limit, ellipsis)
        !! Draw UTF-8 text, one code point per cell (no wide-character evidence yet);
        !! with `ellipsis`, a clipped string ends in U+2026.
        type(tui_backend_t), intent(inout) :: self
        integer, intent(in) :: x, y, fg, bg, limit
        character(*), intent(in) :: value
        logical, intent(in) :: ellipsis
        integer :: pos, col, cp, nb

        pos = 1
        col = 0
        do while (pos <= len_trim(value) .and. col < limit)
            call utf8_decode(value, pos, cp, nb)
            pos = pos + nb
            if (ellipsis .and. col == limit - 1 .and. pos <= len_trim(value)) cp = 8230
            call put_cell(self, x + col, y, cp, fg, bg)
            col = col + 1
        end do
    end subroutine draw_string

    subroutine put_cell(self, x, y, ch, fg, bg)
        type(tui_backend_t), intent(inout) :: self
        integer, intent(in) :: x, y, ch, fg, bg
        if (x < 0 .or. y < 0 .or. x >= self%cols .or. y >= self%rows) return
        if (tb_set_cell(int(x, c_int), int(y, c_int), int(ch, c_int32_t), &
            int(fg, c_int32_t), int(bg, c_int32_t)) /= TB_OK) call draw_failure(self)
    end subroutine put_cell

    subroutine tui_clipboard_set(self, text)
        !! OSC 52: the terminal puts the text on the system clipboard (also over
        !! ssh, where terminals allow it).
        class(tui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text
        integer(c_int8_t), allocatable :: bytes(:)
        character(len=:), allocatable :: b64
        integer :: n
        self%clip = text
        if (len(text) == 0 .or. .not. self%active) return
        bytes = transfer(text, bytes)
        n = 4 * ((len(text) + 2) / 3)
        allocate(character(len=n) :: b64)
        call base64_encode(bytes, len(text), b64, 0)
        call tty_send(ESC // "]52;c;" // b64 // ESC // "\")
    end subroutine tui_clipboard_set

    pure logical function tui_ctrl_c_quits(input) result(quits)
        !! Ctrl+C ends an application with no shortcuts of its own; one with
        !! shortcuts gets it as a key (Copy) and quits its own way.
        type(input_state_t), intent(in) :: input
        quits = input%claimed_count == 0
    end function tui_ctrl_c_quits

    subroutine tui_clipboard_get(self, text)
        !! The text this application put on the clipboard last.
        class(tui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: text
        text = ""
        if (allocated(self%clip)) text = self%clip
    end subroutine tui_clipboard_get

    subroutine tui_set_title(self, title)
        class(tui_backend_t), intent(inout) :: self
        character(*), intent(in) :: title
        if (self%active) call tty_send(ESC // "]2;" // title // ESC // "\")
    end subroutine tui_set_title

    logical function tui_is_available()
        character(len=256) :: value
        integer :: status

        call get_environment_variable("FORTUI_HEADLESS", value, status=status)
        if (status == 0 .and. trim(value) == "1") then
            tui_is_available = .false.
            return
        end if
#ifdef _WIN32
        tui_is_available = system_is_terminal(0)
#else
        call get_environment_variable("TERM", value, status=status)
        tui_is_available = status == 0 .and. len_trim(value) > 0
#endif
    end function tui_is_available

    subroutine tui_network(self, transport)
        !! Plain HTTP over sockets that never block the frame.
        class(tui_backend_t), intent(inout) :: self
        class(net_transport_t), allocatable, intent(out) :: transport
        allocate (transport, source=system_transport(self%waker()))
    end subroutine tui_network

end module fortui_tui
