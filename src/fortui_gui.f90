module fortui_gui
    !! Graphical backend in Fortran: an X11 window and its input from fortwin,
    !! drawing through fortgfx (Vulkan; the CPU renderer for offscreen frames
    !! without a GPU), text from fortfont with fonts found by fortui_fonts.
    !!
    !! The frame is painted by the current theme's painter (fortui_paint) into a
    !! display list in physical pixels: rectangles, lines and points become
    !! instances of one signed-distance shader (exact pixels for square edges,
    !! antialiased for rounded ones), text and images become textured quads drawn
    !! 1:1 with nearest sampling for glyphs, so text stays sharp. Glyphs come from
    !! atlas textures; a character the face lacks comes from a fallback font set on
    !! the face's own baseline. Canvas point and line layers stay on the GPU and
    !! are drawn with the view as a transform.
    use iso_c_binding
    use iso_fortran_env, only: int8, int32, int64
    use fortui_files, only: FILE_PENDING, FILE_ACCEPTED, FILE_CANCELLED, FILE_FAILED
    use fortui_backend, only: ui_backend_t, ui_backend_caps_t
    use fortui_net_transport, only: net_transport_t
    use fortui_net_system, only: system_transport
    use fortui_frame, only: ui_frame_t, ui_node_t, ui_layer_ref_t, LAYER_POINTS, LAYER_IMAGE, LAYER_CELLS, LAYER_MESH, LAYER_SPRITES, &
        CELL_BOLD, CELL_ITALIC, CELL_UNDERLINE, CELL_STRIKE, CELL_CONT, CELL_WIDE, CELL_CURSOR, CELL_BAR, &
        UI_TEXT_INPUT, UI_TEXT_AREA, UI_LINK
    use fortui_canvas, only: canvas_layer_t, canvas_store_t, image_pixels, LENT_AREAS
    use fortui_job, only: job_t, job_start, job_done, job_wait
    use fortui_mesh, only: canvas_camera_t, mesh_raster
    use fortui_input, only: input_state_t, input_host_event, input_update_pointer, input_drag_over, input_drop, input_scroll, input_pinch, &
        input_type_text, input_set_time, input_key_press, KEY_NONE, &
        KEY_ENTER, KEY_ESCAPE, KEY_TAB, KEY_BACKSPACE, KEY_DELETE, KEY_HOME, KEY_END, &
        KEY_ARROW_LEFT, KEY_ARROW_RIGHT, KEY_ARROW_UP, KEY_ARROW_DOWN, KEY_PAGE_UP, &
        KEY_PAGE_DOWN, KEY_SPACE, KEY_INSERT, KEY_F1, MOD_CTRL, MOD_ALT, MOD_SHIFT, MOD_META
    use fortui_paint, only: paint_list_t, paint_frame, paint_face, PAINT_RECT, PAINT_LINE, &
        PAINT_TEXT, PAINT_CLIP, PAINT_UNCLIP, PAINT_CANVAS, PAINT_ICON, PATTERN_CHECKER
    use fortui_theme, only: theme, FACE_REGULAR, FACE_STRONG, FACE_MONO, FACE_CELL, cell_font_family, &
        STYLE_NATIVE, theme_follows_desktop, theme_told
    use fortui_records, only: frame_records
    use fortui_text, only: text_use_measurement, text_use_cell_measure, utf8_encode
    use fortui_fonts, only: font_for, font_lookup
    use fortui_boxes, only: is_box, box_margin, box_coverage
    use fortui_width, only: char_width
    use fortui_clusters, only: cluster_points, cluster_is_emoji
    use fortui_measure, only: ui_font_used
    use fortui_error, only: report_error
    use fortwin, only: window_t, win_event_t, win_open, win_close, win_next_event, win_wait, &
        win_wake, win_set_title, win_set_size, win_set_visible, win_set_background, &
        win_maximize, win_set_fullscreen, win_set_cursor, &
        win_clipboard_set, win_clipboard_get, win_primary_set, win_primary_get, win_flush, &
        win_mods_down, win_time, win_native_handle, WIN_EV_CLOSE, WIN_EV_RESIZE, WIN_EV_EXPOSE, WIN_EV_MOTION, &
        WIN_EV_BUTTON_DOWN, WIN_EV_BUTTON_UP, WIN_EV_WHEEL, WIN_EV_PINCH, WIN_EV_KEY_DOWN, WIN_EV_TEXT, &
        WIN_EV_MENU, WIN_EV_LOOK, &
        WIN_EV_LEAVE, WIN_MOD_SHIFT, WIN_MOD_CTRL, WIN_MOD_ALT, WIN_MOD_META, &
        WIN_CURSOR_DEFAULT, WIN_CURSOR_TEXT, WIN_CURSOR_POINTER
    use fortwin, only: win_drag, WIN_EV_DRAG, WIN_EV_DROP
    use fortwin, only: win_lends_frames, win_has_frame, win_frame_place, win_frame_done, win_takes_strips, win_show_strip
    use fortwin, only: win_present_pixels, win_pop_open_file, win_set_menu, win_clipboard_html, win_metal_layer
    use fortwin_keys, only: WIN_KEY_ENTER, WIN_KEY_ESCAPE, WIN_KEY_BACKSPACE, &
        WIN_KEY_TAB, WIN_KEY_SPACE, WIN_KEY_DELETE, WIN_KEY_RIGHT, WIN_KEY_LEFT, WIN_KEY_DOWN, &
        WIN_KEY_UP, WIN_KEY_HOME, WIN_KEY_END, WIN_KEY_PAGE_UP, WIN_KEY_PAGE_DOWN, &
        WIN_KEY_INSERT, WIN_KEY_F1
    use fortgfx_list, only: gfx_list_t, gfx_list_reset, gfx_add_shape, gfx_add_quad, &
        gfx_add_layer, gfx_add_piece, gfx_piece_new, gfx_piece_release, gfx_piece_clear, gfx_piece_picture
    use fortgfx_gpu_async, only: gpu_start_window, gpu_start_ready, gpu_start_finish
    use fortgfx_gpu, only: gfx_gpu_t, gpu_open_offscreen, gpu_close, &
        gpu_resize, gpu_render, gpu_await_image, gpu_read, gpu_texture_create, gpu_texture_update, &
        gpu_texture_release, gpu_layer_set, gpu_layer_release
    use fortgfx_card, only: gfx_card_t, card_render, card_paint, card_paints, card_close, card_open_later
    use fortgfx_cpu, only: gfx_cpu_t, cpu_find_changes, cpu_paint_strip, TILE, cpu_texture_create, cpu_texture_update, &
        cpu_texture_share, cpu_texture_release, cpu_layer_set, cpu_layer_release
    use fortfont, only: font_glyph_at, font_glyph_index, font_sequence_glyph, font_advance_units, &
        font_set_char_size
    use fortui_icon_theme, only: icon_art_t, icon_theme_art
    use fortfont, only: font_t, glyph_t, font_open_file, font_set_hinting, font_set_style, font_has, font_glyph, font_kerning_units, &
        font_advance, font_advance26, font_glyph_box
    use fortui_system, only: appkit_present, appkit_event, appkit_pending, appkit_appearance, &
        appkit_text_width, native_open, native_poll, native_result, native_close
    implicit none
    private

    public :: gui_backend_t, gui_is_available, gui_read_pixels, gui_inject, gui_frame_cursor

    integer, parameter :: ATLAS = 1024 ! width of an atlas page in pixels, and its largest height
    integer, parameter :: ATLAS_FIRST = 256 ! height of the first page, each further one is twice as high
    integer, parameter :: MAX_SLOTS = 256
    integer, parameter :: MIP_LEVELS = 16 ! halvings of an image kept on the GPU
    ! Families asked for what a font lacks, in the order of the usual Linux desktop.
    character(len=*), parameter :: FALLBACK_FAMILIES(18) = [character(len=21) :: &
        "Noto Sans", "DejaVu Sans", "Noto Sans Mono", "DejaVu Sans Mono", "Noto Sans CJK SC", &
        "Noto Sans SC", "Source Han Sans SC", "WenQuanYi Micro Hei", "Microsoft YaHei", &
        "PingFang SC", "Hiragino Sans GB", "Adwaita Mono", "Cascadia Code", &
        "Noto Sans Symbols 2", "Noto Color Emoji", "Symbols Nerd Font", "* Nerd Font", &
        "PowerlineSymbols"]
    integer, parameter :: EMOJI_FAMILY = 15, FIRST_ICONS = 16
    ! For a font of code the monospaced ones come first.
    integer, parameter :: AFTER_MONO(18) = [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 2, 1, 14, 15, &
        16, 17, 18]
    integer, parameter :: UNTRIED = -1
    integer, parameter :: RECENT = 8192

    type :: shared_font_t
        !! A fallback font, of up to 20 MB: read once and set to the size and
        !! style of the slot that draws with it.
        character(len=:), allocatable :: path
        integer :: index = 0, size26 = 0
        logical :: bold = .false., italic = .false.
        logical :: ok = .false.
        type(font_t) :: font
    end type shared_font_t

    type :: face_slot_t
        !! A theme face at a pixel size, or a family of canvas runs (face
        !! FACE_RUN): its font, the fallbacks, metrics.
        integer :: face = 0, px = 0
        integer :: size26 = 0 ! the exact size, 26.6
        character(len=64) :: family = ""
        logical :: bold = .false., italic = .false.
        character(len=:), allocatable :: path ! of the font, and its face there
        integer :: index = 0
        logical :: own_face = .false. ! the font is the family's bold or italic one, not that of path
        ! Slots are reused; the epoch tells a glyph of an earlier occupant apart.
        integer :: epoch = 0
        type(font_t) :: font
        ! In shared_fonts, 0 if there is none: the regular face of a bold or
        ! italic slot, and each family in the slot's style and its regular face.
        integer :: regular = UNTRIED
        integer :: fallback(2, size(FALLBACK_FAMILIES)) = UNTRIED
        logical :: mono = .false. ! monochrome (pixel designs)
        logical :: light = .false. ! light hinting: fractional advances (as SDL_ttf)
        integer :: height = 0, ascent = 0
        ! Baseline below the middle of a line, so that capitals are centred in it.
        real :: drop = 0.0
        logical :: ok = .false.
        ! Layout metrics of code points 0..255: advance (26.6), ink left and width.
        logical :: known(0:255) = .false.
        integer :: adv26(0:255) = 0, ink_left(0:255) = 0, ink_width(0:255) = 0
    end type face_slot_t

    type :: glyph_entry_t
        !! A glyph placed in an atlas page (key: slot, its epoch and code point).
        integer :: slot = 0, cp = -1, epoch = 0
        integer :: page = 0, x = 0, y = 0, w = 0, h = 0
        integer :: left = 0, top = 0
        integer :: cells = 0 ! fitted into so many cells, 0: as the font has it
        logical :: colour = .false.
    end type glyph_entry_t

    type :: page_t
        integer :: texture = 0, height = 0, shelf_y = 0, shelf_h = 0, cursor_x = 0
    end type page_t

    type :: icon_entry_t
        !! An icon placed in an atlas page (key: theme, name, size, state).
        character(len=:), allocatable :: key
        integer :: page = 0, x = 0, y = 0, w = 0, h = 0
        logical :: colour = .false.
    end type icon_entry_t

    type :: pixels_t
        integer :: w = 0, h = 0
        integer(int32), allocatable :: px(:)
    end type pixels_t

    type :: halving_t
        !! Levels first+1 to last of an image, made on a thread from src
        !! (level first) into out.
        integer :: first = 0, last = 0
        type(pixels_t) :: src
        type(pixels_t) :: out(MIP_LEVELS)
    end type halving_t

    type :: gpu_layer_t
        integer :: serial = 0, version = -1, index_version = -1, vertex_version = -1
        integer :: count = 0, width = 0, height = 0, texture = 0
        logical :: is_old = .true. ! the texture has not got the present image
        integer :: areas_shown = 0 ! of a lent image: its area_count when last drawn
        ! An image drawn much smaller than it is uses mip(k), the image halved
        ! k times by averaging, so thin lines grey out instead of flickering
        ! away. Levels are made on a thread when first drawn, each from the one
        ! above, and deep keeps the smallest made so far for the next smaller.
        integer :: mip(MIP_LEVELS) = 0, deep_level = 0, deep_w = 0, deep_h = 0
        integer(int32), allocatable :: deep(:)
        type(job_t) :: job
        type(halving_t), pointer :: halving => null()
        real(c_float), allocatable :: data(:, :)
    end type gpu_layer_t

    type :: cell_row_t
        !! What a row of cells showed when its letters were put into `piece`.
        integer :: piece = 0
        logical :: one_bg = .false.   ! behind all its cells
        logical :: has_lines = .false. ! below or through the text, or a bar cursor
        integer(int32), allocatable :: cp(:), fg(:), bg(:), attr(:)
    end type cell_row_t

    type :: cell_grid_t
        !! The letters of a grid, kept by rows: a frame looks at the letters
        !! again only in the rows that changed.
        real :: place(4) = 0.0 ! left, top, width and height of a cell, in pixels
        integer :: size26 = 0, epoch = -1
        type(cell_row_t), allocatable :: rows(:)
    end type cell_grid_t

    type, extends(ui_backend_t) :: gui_backend_t
        !! `offscreen` renders frames of the configured size without a window
        !! (tests read them with gui_read_pixels); on the GPU when there is one.
        logical :: offscreen = .false.
        !! The menus last given to the system menu bar.
        character(len=:), allocatable :: menu_spec
        !! Draw on the CPU even where a GPU is available (tests compare both).
        logical :: cpu_only = .false.
        ! The GPU drew a frame of FortUI's own since it last cleared the window.
        logical :: gpu_drawn = .false.
        !! The window is shown once a frame was drawn, never empty; until then it
        !! has the frame's background colour, which the X server paints.
        logical :: show_pending = .false., drawn = .false.
        real :: window_bg(3) = -1.0
        logical :: active = .false., close_requested = .false., gpu = .false.
        type(window_t) :: win
        type(gfx_gpu_t), pointer :: dev => null()
        type(c_ptr) :: gpu_start = c_null_ptr
        logical :: gpu_asked = .false. ! for the window, which may have none
        logical :: is_native_only = .false. ! the system's controls show all of the last frame
        logical :: shows_pixels = .false. ! the window shows what the CPU painted
        type(gfx_cpu_t) :: cpu
        type(gfx_card_t) :: card ! paints what cpu knows, alone or with a GPU
        type(gfx_list_t) :: list
        type(paint_list_t) :: paint
        !> The frame's records for the system's controls (theme macos).
        character(len=:), allocatable :: native_records
        integer :: pw = 1, ph = 1
        real :: scale = 1.0
        integer :: frame_no = 0
        integer :: clip(4) = 0
        ! the canvas being recorded's own clip, which canvas_clip narrows
        integer :: canvas_clip(4) = 0
        integer :: clip_stack(4, 32) = 0
        integer :: clip_depth = 0
        type(gpu_layer_t), allocatable :: layers(:)
        type(cell_grid_t), allocatable :: grids(:) ! of the same store slots
        type(glyph_entry_t), allocatable :: glyphs(:)
        integer :: nglyphs = 0
        type(icon_entry_t), allocatable :: icons(:)
        integer :: nicons = 0
        ! Per-backend atlas lookup for code points 0..255 per font slot.
        integer :: recent(0:RECENT - 1) = 0 ! entry last found for a slot and code point, by hash
        ! Smooth zooming: reuse cached glyph atlases while zoom changes, then sharpen.
        real :: last_run_z = -1.0
        double precision :: zoom_settled_at = -1d0
        type(page_t), allocatable :: pages(:)
        integer :: npages = 0
        type(win_event_t), allocatable :: queue(:)
        integer :: nqueue = 0
        logical :: has_rest = .false.               ! the queue is what the last frame left
        ! When the last frame had taken all events, and when those of this one came at the earliest
        double precision :: listened_at = 0d0, heard_at = 0d0
        logical :: pointer_down = .false.
        logical :: redraw = .false.
        real :: retry_delay = 0.0
        type(c_ptr) :: file_request = c_null_ptr
        integer(int64) :: file_owner = 0
        integer :: file_status = FILE_CANCELLED
    contains
        procedure :: file_open => gb_file_open
        procedure :: file_poll => gb_file_poll
        procedure :: file_cancel => gb_file_cancel
        procedure :: name => gb_name
        procedure :: init => gb_init
        procedure :: shutdown => gb_shutdown
        procedure :: poll => gb_poll
        procedure :: present => gb_present
        procedure :: present_news => gb_present_news
        procedure :: should_close => gb_should_close
        procedure :: keep_open => gb_keep_open
        procedure :: install_text_metrics => gb_metrics
        procedure :: capabilities => gb_caps
        procedure :: clipboard_set => gb_clipboard_set
        procedure :: clipboard_get => gb_clipboard_get
        procedure :: clipboard_set_html => gb_clipboard_set_html
        procedure :: clipboard_html => gb_clipboard_html
        procedure :: set_title => gb_set_title
        procedure :: waker => gb_waker
        procedure :: network => gb_network
        procedure :: set_window_size => gb_set_window_size
        procedure :: set_window_visible => gb_set_window_visible
        procedure :: maximize_window => gb_maximize_window
        procedure :: set_fullscreen => gb_set_fullscreen
        procedure :: open_url => gb_open_url
        procedure :: pop_open_file => gb_pop_open_file
        procedure :: primary_set => gb_primary_set
        procedure :: drag => gb_drag
        procedure :: primary_get => gb_primary_get
    end type gui_backend_t

    ! Fonts, shared with text measurement across active GUI windows.
    type(face_slot_t), save, target :: slots(MAX_SLOTS)
    type(shared_font_t), allocatable, save, target :: shared_fonts(:)
    integer, save :: nshared = 0
    integer, save :: nslots = 0, slot_epoch = 0, active_backends = 0
    integer, parameter :: FACE_RUN = -1
    character(len=192), save :: slots_theme = ""
    real, save :: px_scale = 1.0
    logical, save :: measuring = .false.

contains

    logical function gb_file_open(self, request, title, folder, extensions, directory) &
            result(started)
        class(gui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
        character(*), intent(in) :: title, folder, extensions
        logical, intent(in) :: directory
        started = .false.
        if (.not. self%active .or. self%offscreen) return
        call native_close(self%file_request)
        self%file_request = native_open(win_native_handle(self%win), &
            int(self%win%id, c_int64_t), title // c_null_char, &
            folder // c_null_char, extensions // c_null_char, merge(1_c_int, 0_c_int, directory), &
            c_funloc(win_wake))
        started = c_associated(self%file_request)
        self%file_owner = request
        self%file_status = FILE_PENDING
    end function
    subroutine gb_file_poll(self, request, status, path)
        class(gui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
        integer, intent(out) :: status
        character(:), allocatable, intent(out) :: path
        character(c_char), allocatable :: bytes(:)
        integer(c_int) :: n, copied
        integer :: k
        path = ""
        status = FILE_CANCELLED
        if (request /= self%file_owner .or. .not. c_associated(self%file_request)) return
        status = native_poll(self%file_request)
        self%file_status = status
        if (status == FILE_PENDING) return
        if (status == FILE_ACCEPTED) then
            allocate(bytes(1))
            n = native_result(self%file_request, bytes, 0_c_int)
            if (n > 0) then
                deallocate(bytes)
                allocate(bytes(n + 1))
                copied = native_result(self%file_request, bytes, n + 1)
                if (copied == n) then
                    path = repeat(" ", n)
                    do k = 1, n
                        path(k:k) = bytes(k)
                    end do
                else
                    status = FILE_FAILED
                end if
            else
                status = FILE_FAILED
            end if
        end if
        call native_close(self%file_request)
        self%file_request = c_null_ptr
    end subroutine
    subroutine gb_file_cancel(self, request)
        class(gui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
        if (request /= self%file_owner) return
        call native_close(self%file_request)
        self%file_request = c_null_ptr
        self%file_status = FILE_CANCELLED
    end subroutine

    ! --- identity -----------------------------------------------------------------------

    function gb_name(self) result(name)
        class(gui_backend_t), intent(in) :: self
        character(len=:), allocatable :: name
        name = "gui"
        if (self%offscreen) name = "gui-offscreen"
    end function gb_name

    function gb_caps(self) result(caps)
        class(gui_backend_t), intent(in) :: self
        type(ui_backend_caps_t) :: caps
        caps%graphical = .true.
        caps%canvas_layers = .true.
        caps%proportional_text = .true.
        caps%event_waiting = .not. self%offscreen
        caps%high_dpi = .true.
        caps%pointer = .true.
        caps%text_entry = .true.
#ifdef __APPLE__
        caps%native_menus = .not. self%offscreen
#endif
    end function gb_caps

    logical function gui_is_available()
        !! An X display or a desktop (FORTDESK) is named, or the whole screen
        !! asked for (FORTWIN=screen), unless headless tests ask for none with
        !! FORTUI_HEADLESS=1. Opening it and the GPU is left to init.
        character(len=256) :: v
        character(len=8), parameter :: PLACES(3) = [character(8) :: "DISPLAY", "FORTDESK", "FORTWIN"]
        integer :: n, st, k
        gui_is_available = .false.
        call get_environment_variable("FORTUI_HEADLESS", v, n, st)
        if (st == 0 .and. trim(v) == "1") return
#if defined(_WIN32) || defined(__APPLE__) || defined(FORTUI_FORTOS)
        gui_is_available = .true.
#else
        do k = 1, size(PLACES)
            call get_environment_variable(trim(PLACES(k)), v, n, st)
            if (st == 0 .and. n > 0) gui_is_available = .true.
        end do
#endif
    end function gui_is_available

    ! --- life cycle -----------------------------------------------------------------------------

    logical function gb_init(self)
        class(gui_backend_t), intent(inout) :: self
        gb_init = .false.
        self%gpu = .false.
        self%gpu_asked = .false.
        self%close_requested = .false.
        self%drawn = .false.
        self%window_bg = -1.0
        self%frame_no = 0
        self%nqueue = 0
        self%has_rest = .false.
        self%redraw = .false.
        self%retry_delay = 0.0
        self%last_run_z = -1.0
        self%zoom_settled_at = -1d0
        allocate(self%dev)
        if (self%offscreen) then
            self%pw = max(1, nint(self%config%width * self%scale))
            self%ph = max(1, nint(self%config%height * self%scale))
            if (.not. self%cpu_only) self%gpu = gpu_open_offscreen(self%dev, self%pw, self%ph)
        else
            if (.not. win_open(self%win, trim(self%config%title), self%config%width, &
                self%config%height, visible=.false., class=program_name())) then
                call report_error("fortui_gui", "init", "cannot open a window on the display")
                deallocate(self%dev)
                return
            end if
            self%show_pending = .not. self%config%hidden
            self%pw = self%win%width
            self%ph = self%win%height
            self%scale = self%win%scale
#if !defined(_WIN32) && !defined(__APPLE__)
            ! Without an X server Vulkan has no window. The system takes pixels there,
            ! painted by the CPU and by the GPU functions that the program brings.
            if (.not. (c_associated(self%win%conn) .or. self%cpu_only)) call card_open_later(self%card)
#endif
        end if
        px_scale = self%scale
        allocate (self%layers(8), self%glyphs(4096), self%pages(4), self%queue(256))
        call gfx_list_reset(self%list, self%pw, self%ph, [0.0, 0.0, 0.0, 1.0])
        self%active = .true.
        active_backends = active_backends + 1
        gb_init = .true.
    end function gb_init

#ifndef _WIN32
    subroutine open_gpu(self)
        !! Once large frames follow each other. The first ones are painted by the
        !! CPU: loading a driver holds up everything else that loads a library, and
        !! a program with small frames never needs it.
        class(gui_backend_t), intent(inout) :: self
        self%gpu_asked = .true.
#ifdef __APPLE__
        ! Vulkan through MoltenVK onto a layer under the system's controls.
        self%gpu_start = gpu_start_window(self%dev, win_metal_layer(self%win), 0, self%pw, self%ph, self%waker())
#else
        self%gpu_start = gpu_start_window(self%dev, self%win%conn, self%win%id, self%pw, self%ph, self%waker())
#endif
    end subroutine open_gpu
#endif

    function program_name() result(name)
        character(len=:), allocatable :: name
        character(len=1024) :: exe
        integer :: k
        call get_command_argument(0, exe)
        k = index(exe, "/", back=.true.)
        name = trim(exe(k + 1:))
        if (len(name) == 0) name = "fortui"
    end function program_name

    subroutine gb_shutdown(self)
        class(gui_backend_t), intent(inout) :: self
        if (.not. self%active) return
        call gb_file_cancel(self, self%file_owner)
        call release_pages(self)
        if (c_associated(self%gpu_start)) self%gpu = gpu_start_finish(self%gpu_start)
        if (associated(self%dev)) then
            call gpu_close(self%dev)
            deallocate(self%dev)
        end if
        if (.not. self%offscreen) call win_close(self%win)
        self%active = .false.
        call card_close(self%card)
        self%cpu = gfx_cpu_t()
        deallocate(self%layers, self%glyphs, self%pages, self%queue)
        active_backends = max(0, active_backends - 1)
        if (active_backends == 0) then
            nslots = 0
            slot_epoch = slot_epoch + 1
            nshared = 0
            if (allocated(shared_fonts)) deallocate (shared_fonts)
            measuring = .false.
        end if
    end subroutine gb_shutdown

    logical function gb_should_close(self)
        class(gui_backend_t), intent(in) :: self
        gb_should_close = self%close_requested
    end function gb_should_close

    subroutine gb_keep_open(self)
        class(gui_backend_t), intent(inout) :: self
        self%close_requested = .false.
    end subroutine gb_keep_open

    ! --- platform services --------------------------------------------------------------------------

    subroutine gb_clipboard_set(self, text)
        class(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text
        if (.not. self%active .or. self%offscreen) return
        call win_clipboard_set(self%win, text)
    end subroutine gb_clipboard_set

    subroutine gb_clipboard_set_html(self, text, html)
        class(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text, html
        if (.not. self%active .or. self%offscreen) return
        call win_clipboard_set(self%win, text, html=html)
    end subroutine gb_clipboard_set_html

    subroutine gb_clipboard_html(self, html)
        class(gui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: html
        html = ""
        if (.not. self%active .or. self%offscreen) return
        html = win_clipboard_html(self%win)
    end subroutine gb_clipboard_html

    subroutine gb_clipboard_get(self, text)
        class(gui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: text
        text = ""
        if (.not. self%active .or. self%offscreen) return
        text = win_clipboard_get(self%win)
    end subroutine gb_clipboard_get

    subroutine gb_primary_set(self, text)
        class(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text
        if (.not. self%active .or. self%offscreen) return
        call win_primary_set(self%win, text)
    end subroutine gb_primary_set

    subroutine gb_primary_get(self, text)
        class(gui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: text
        text = ""
        if (.not. self%active .or. self%offscreen) return
        text = win_primary_get(self%win)
    end subroutine gb_primary_get

    subroutine gb_set_title(self, title)
        class(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: title
        if (.not. self%active .or. self%offscreen) return
        call win_set_title(self%win, title)
    end subroutine gb_set_title

    subroutine gb_set_window_size(self, width, height)
        !! Logical units to pixels.
        class(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: width, height
        if (.not. self%active .or. self%offscreen) return
        call win_set_size(self%win, nint(real(width) * self%scale), nint(real(height) * self%scale))
    end subroutine gb_set_window_size

    subroutine gb_set_window_visible(self, visible)
        class(gui_backend_t), intent(inout) :: self
        logical, intent(in) :: visible
        if (.not. self%active .or. self%offscreen) return
        self%show_pending = visible .and. .not. self%drawn
        if (self%show_pending) return
        call win_set_visible(self%win, visible)
    end subroutine gb_set_window_visible

    subroutine gb_maximize_window(self)
        class(gui_backend_t), intent(inout) :: self
        if (.not. self%active .or. self%offscreen) return
        call win_maximize(self%win)
    end subroutine gb_maximize_window

    subroutine gb_set_fullscreen(self, on)
        class(gui_backend_t), intent(inout) :: self
        logical, intent(in) :: on
        if (.not. self%active .or. self%offscreen) return
        call win_set_fullscreen(self%win, on)
    end subroutine gb_set_fullscreen

    subroutine gb_open_url(self, url)
        !! The desktop's handler (open on macOS, xdg-open elsewhere), not waited for.
        class(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: url
        integer :: st
        if (self%offscreen) return
        if (index(url, "'") > 0) return
#ifdef __APPLE__
        call execute_command_line("open '" // url // "' >/dev/null 2>&1 &", wait=.false., &
            exitstat=st)
#else
        call execute_command_line("xdg-open '" // url // "' >/dev/null 2>&1 &", wait=.false., &
            exitstat=st)
#endif
    end subroutine gb_open_url

    logical function gb_drag(self, kind, text) result(is_carried)
        class(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: kind
        character(*), intent(in) :: text
        is_carried = .false.
        if (.not. self%active .or. self%offscreen) return
        is_carried = win_drag(self%win, kind, text)
    end function gb_drag

    function gb_pop_open_file(self) result(path)
        class(gui_backend_t), intent(inout) :: self
        character(len=:), allocatable :: path
        path = ""
        if (.not. self%active .or. self%offscreen) return
        path = win_pop_open_file()
    end function gb_pop_open_file

    function gb_waker(self) result(fn)
        class(gui_backend_t), intent(in) :: self
        type(c_funptr) :: fn
        fn = c_null_funptr
        if (self%active .and. .not. self%offscreen) fn = c_funloc(win_wake)
    end function gb_waker

    ! --- input --------------------------------------------------------------------------------------------

    subroutine gb_poll(self, input, wait)
        !! Give the queued events to the frame; block for the next one when the
        !! runtime allows idle waiting and nothing is queued.
        class(gui_backend_t), intent(inout) :: self
        type(input_state_t), intent(inout) :: input
        logical, intent(in) :: wait
        type(win_event_t) :: ev
        real :: timeout, rem
        double precision :: now
        logical :: file_ready
        integer :: previous_status
        if (.not. self%active) return
        now = real(win_time(), kind(1.0d0))
        call input_set_time(input, now)
        if (self%zoom_settled_at > 0d0 .and. now >= self%zoom_settled_at) then
            self%zoom_settled_at = -1d0
            self%redraw = .true.
        end if
        if (c_associated(self%gpu_start)) then
            if (gpu_start_ready(self%gpu_start) /= 0) then
                self%gpu = gpu_start_finish(self%gpu_start)
                if (self%gpu) then
                    call release_pages(self)
                    self%layers = gpu_layer_t()
                    call card_close(self%card)
                    self%cpu = gfx_cpu_t()
                    call gpu_resize(self%dev, self%pw, self%ph)
                    self%redraw = .true.
                    self%retry_delay = 0.0
                else
                    ! The CPU frames that bridged the start keep drawing the window.
#ifndef __APPLE__
                    ! macOS has no Vulkan of its own, so its absence is no error.
                    call report_error("fortui_gui", "init", &
                        "cannot initialize Vulkan, drawing on the CPU")
#endif
                    call gpu_close(self%dev)
                end if
            end if
        end if
        file_ready = .false.
        if (c_associated(self%file_request)) then
            previous_status = self%file_status
            self%file_status = native_poll(self%file_request)
            file_ready = self%file_status /= previous_status
        end if
        if (.not. self%offscreen) then
            do while (win_next_event(self%win, ev))
                call enqueue(self, ev)
            end do
            ! Pictures that follow each other wait for the screen here: what is entered
            ! meanwhile still goes into the next one.
            if (self%gpu .and. .not. self%win%hidden .and. (self%nqueue > 0 .or. .not. wait)) then
                call gpu_await_image(self%dev)
                do while (win_next_event(self%win, ev))
                    call enqueue(self, ev)
                end do
            end if
        end if
        if (.not. self%has_rest) self%heard_at = merge(self%listened_at, now, self%nqueue > 0)
        if (.not. self%offscreen) then
            if (wait .and. self%nqueue == 0 .and. .not. self%close_requested .and. .not. file_ready &
                .and. appkit_pending() == 0) then
                timeout = self%wake_in
                if (self%redraw) then
                    ! A lost surface must not turn idle redraws into a busy loop.
                    timeout = self%retry_delay
                    if (self%wake_in >= 0.0) timeout = min(timeout, self%wake_in)
                end if
                if (self%zoom_settled_at > 0d0) then
                    rem = real(max(0d0, self%zoom_settled_at - now))
                    if (timeout < 0.0) timeout = rem
                    timeout = min(timeout, rem)
                end if
                self%waits = self%waits + 1
                call win_wait(self%win, timeout)
                do while (win_next_event(self%win, ev))
                    call enqueue(self, ev)
                end do
                now = real(win_time(), kind(1.0d0))
                call input_set_time(input, now)
                self%heard_at = now
                if (self%zoom_settled_at > 0d0 .and. now >= self%zoom_settled_at) then
                    self%zoom_settled_at = -1d0
                    self%redraw = .true.
                end if
            end if
        end if
        self%listened_at = now
        input%click_time = self%heard_at
        call apply_events(self, input)
        if (theme%kind == STYLE_NATIVE) call native_events(input)
        if (file_ready) input%resized = .true.
        if (self%close_requested) call gb_file_cancel(self, self%file_owner)
        if (self%redraw) then
            input%resized = .true.
            self%redraw = .false.
        end if
        input%mods_down = 0
        if (.not. self%offscreen) input%mods_down = mods_of(win_mods_down(self%win))
        input%width = max(1, nint(real(self%pw) / self%scale))
        input%height = max(1, nint(real(self%ph) / self%scale))
        input%scale = self%scale
        px_scale = self%scale
    end subroutine gb_poll

    subroutine native_events(input)
        !! What the system's controls reported (activated, focused, edited,
        !! submitted) as the frame's host events.
        type(input_state_t), intent(inout) :: input
        character(kind=c_char, len=512) :: id
        character(kind=c_char, len=:), allocatable :: value
        integer(c_int) :: kind
        allocate (character(kind=c_char, len=262144) :: value)
        do while (appkit_event(kind, id, int(len(id), c_int), value, int(len(value), c_int)) /= 0)
            call input_host_event(input, int(kind), id(1:index(id, c_null_char) - 1), &
                value(1:index(value, c_null_char) - 1))
        end do
    end subroutine native_events

    subroutine enqueue(self, ev)
        type(gui_backend_t), intent(inout) :: self
        type(win_event_t), intent(in) :: ev
        if (self%nqueue == size(self%queue)) then
            ! Full: drop the oldest event.
            self%queue(1:self%nqueue - 1) = self%queue(2:self%nqueue)
            self%nqueue = self%nqueue - 1
        end if
        self%nqueue = self%nqueue + 1
        self%queue(self%nqueue) = ev
    end subroutine enqueue

    subroutine apply_events(self, input)
        type(gui_backend_t), intent(inout) :: self
        type(input_state_t), intent(inout) :: input
        integer :: k
        logical :: has_press
        has_press = .false.
        do k = 1, self%nqueue
            associate (ev => self%queue(k))
                ! A frame knows one press. The next one belongs to the next frame.
                if (ev%kind == WIN_EV_BUTTON_DOWN .and. ev%button == 1) then
                    if (has_press) exit
                    has_press = .true.
                end if
                select case (ev%kind)
                case (WIN_EV_CLOSE)
                    self%close_requested = .true.
                case (WIN_EV_RESIZE)
                    self%pw = max(1, self%win%width)
                    self%ph = max(1, self%win%height)
                    if (self%win%scale > 0.0) self%scale = self%win%scale
                    px_scale = self%scale
                    if (self%gpu) call gpu_resize(self%dev, self%pw, self%ph)
                    input%resized = .true.
                case (WIN_EV_EXPOSE)
                    input%resized = .true.
                case (WIN_EV_MOTION)
                    call input_update_pointer(input, ev%x / self%scale, ev%y / self%scale, &
                        self%pointer_down)
                case (WIN_EV_BUTTON_DOWN, WIN_EV_BUTTON_UP)
                    ! Only the left button drives widgets; the middle one is reported.
                    if (ev%button == 2) then
                        if (ev%kind == WIN_EV_BUTTON_DOWN) input%middle_pressed = .true.
                        if (ev%kind == WIN_EV_BUTTON_UP) input%middle_released = .true.
                    end if
                    if (ev%button == 3 .and. ev%kind == WIN_EV_BUTTON_DOWN) then
                        call input_update_pointer(input, ev%x / self%scale, ev%y / self%scale, &
                            self%pointer_down)
                        input%secondary_pressed = .true.
                    end if
                    if (ev%button == 1) then
                        self%pointer_down = ev%kind == WIN_EV_BUTTON_DOWN
                        call input_update_pointer(input, ev%x / self%scale, ev%y / self%scale, &
                            self%pointer_down)
                    end if
                case (WIN_EV_LEAVE)
                    if (.not. self%pointer_down) call input_update_pointer(input, -1.0, -1.0, &
                        .false.)
                case (WIN_EV_WHEEL)
                    call input_update_pointer(input, ev%x / self%scale, ev%y / self%scale, &
                        self%pointer_down)
                    if (abs(ev%wheel_y) > 0.0 .or. abs(ev%wheel_x) > 0.0) &
                        call input_scroll(input, merge(nint(sign(1.0, ev%wheel_y)), 0, &
                            abs(ev%wheel_y) > 0.0), ev%wheel_y, ev%wheel_x)
                case (WIN_EV_DRAG)
                    call input_drag_over(input, ev%x / self%scale, ev%y / self%scale, ev%button)
                case (WIN_EV_DROP)
                    call input_drop(input, ev%x / self%scale, ev%y / self%scale, ev%button, ev%text)
                case (WIN_EV_PINCH)
                    call input_update_pointer(input, ev%x / self%scale, ev%y / self%scale, &
                        self%pointer_down)
                    call input_pinch(input, ev%x / self%scale, ev%y / self%scale, ev%pinch)
                case (WIN_EV_KEY_DOWN)
                    call key_event(input, ev)
                case (WIN_EV_TEXT)
                    if (allocated(ev%text)) call input_type_text(input, ev%text)
                case (WIN_EV_LOOK)
                    if (theme_told(ev%text)) call self%install_text_metrics()
                case (WIN_EV_MENU)
                    input%menu_tag = ev%button
                end select
            end associate
        end do
        self%queue(:self%nqueue - k + 1) = self%queue(k:self%nqueue)
        self%nqueue = self%nqueue - k + 1
        self%has_rest = self%nqueue > 0
    end subroutine apply_events

    pure integer function mods_of(m)
        integer, intent(in) :: m
        mods_of = 0
        if (iand(m, WIN_MOD_CTRL) /= 0) mods_of = ior(mods_of, MOD_CTRL)
        if (iand(m, WIN_MOD_SHIFT) /= 0) mods_of = ior(mods_of, MOD_SHIFT)
        if (iand(m, WIN_MOD_ALT) /= 0) mods_of = ior(mods_of, MOD_ALT)
        if (iand(m, WIN_MOD_META) /= 0) mods_of = ior(mods_of, MOD_META)
    end function mods_of

    subroutine key_event(input, ev)
        type(input_state_t), intent(inout) :: input
        type(win_event_t), intent(in) :: ev
        integer :: key, mods
        mods = mods_of(ev%mods)
        select case (ev%key)
        case (WIN_KEY_ENTER)
            key = KEY_ENTER
        case (WIN_KEY_ESCAPE)
            key = KEY_ESCAPE
        case (WIN_KEY_BACKSPACE)
            key = KEY_BACKSPACE
        case (WIN_KEY_TAB)
            key = KEY_TAB
        case (WIN_KEY_SPACE)
            key = KEY_SPACE
        case (WIN_KEY_DELETE)
            key = KEY_DELETE
        case (WIN_KEY_RIGHT)
            key = KEY_ARROW_RIGHT
        case (WIN_KEY_LEFT)
            key = KEY_ARROW_LEFT
        case (WIN_KEY_DOWN)
            key = KEY_ARROW_DOWN
        case (WIN_KEY_UP)
            key = KEY_ARROW_UP
        case (WIN_KEY_HOME)
            key = KEY_HOME
        case (WIN_KEY_END)
            key = KEY_END
        case (WIN_KEY_PAGE_UP)
            key = KEY_PAGE_UP
        case (WIN_KEY_PAGE_DOWN)
            key = KEY_PAGE_DOWN
        case (WIN_KEY_INSERT)
            key = KEY_INSERT
        case (WIN_KEY_F1:WIN_KEY_F1 + 11)
            key = KEY_F1 + ev%key - WIN_KEY_F1
        case default
            key = KEY_NONE
        end select
        if (key /= KEY_NONE) then
            call input_key_press(input, key, 0, mods, repeat=ev%repeat, widgets=.true., mac=host_is_mac())
        else if (ev%codepoint > 32 .and. iand(mods, MOD_CTRL + MOD_ALT + MOD_META) /= 0) then
            call input_key_press(input, KEY_NONE, ev%codepoint, mods, repeat=ev%repeat, mac=host_is_mac())
        end if
    end subroutine key_event

    logical function host_is_mac()
#ifdef __APPLE__
        host_is_mac = .true.
#else
        host_is_mac = .false.
#endif
    end function

    ! --- fonts -----------------------------------------------------------------------------------------------

    integer function face_px(face, size) result(px)
        !! Pixel size for a logical size: pixel fonts snap to their design grid.
        integer, intent(in) :: face
        real, intent(in) :: size
        real :: grid
        px = max(1, nint(size))
        ! A named cell font is drawn at the size asked for, as terminals do.
        if (face == FACE_CELL .and. len_trim(cell_font_family) > 0) return
        grid = theme%fonts(min(face, FACE_MONO))%grid
        if (theme%fonts(min(face, FACE_MONO))%pixel .and. grid > 0.0) &
            px = nint(grid) * max(1, nint(size / grid))
    end function face_px

    function slots_key() result(key)
        character(len=192) :: key
        key = trim(theme%name) // "|" // trim(cell_font_family)
    end function slots_key

    integer function font_slot(face, px, size26) result(k)
        !! The fonts of a theme face at `px` pixels, or at just size26 / 64
        !! (opened once, kept).
        integer, intent(in) :: face, px
        integer, intent(in), optional :: size26
        character(len=:), allocatable :: path
        logical :: pixel
        integer :: size_px, exact, idx, j
        if (slots_theme /= slots_key()) then
            nslots = 0
            slot_epoch = slot_epoch + 1
            slots_theme = slots_key()
        end if
        size_px = max(1, px)
        exact = 64 * size_px
        if (present(size26)) exact = size26
        do j = 1, nslots
            if (slots(j)%face == face .and. slots(j)%size26 == exact .and. .not. slots(j)%bold .and. &
                .not. slots(j)%italic) then
                k = j
                if (.not. slots(j)%ok) k = 0
                return
            end if
        end do
        if (nslots == size(slots)) then
            nslots = 0
            slot_epoch = slot_epoch + 1
        end if
        pixel = .false.
        path = ""
        idx = 0
        if (face == FACE_CELL .and. len_trim(cell_font_family) > 0) then
            call font_lookup(trim(cell_font_family), "", 0, path, index=idx)
            ! a bitmap-only family is found at its pixel size, not at any size
            if (len(path) == 0) call font_lookup(trim(cell_font_family), "", size_px, path, &
                index=idx)
            if (len(path) == 0) call report_error("fortui_gui", "font", "cell font '" // &
                trim(cell_font_family) // "' is not installed; using the theme's")
            ! A pixel design at a whole multiple of its grid is drawn crisp.
            pixel = any(theme%fonts(FACE_MONO)%families == cell_font_family) .and. &
                theme%fonts(FACE_MONO)%pixel .and. theme%fonts(FACE_MONO)%grid > 0.0
            if (pixel) pixel = modulo(exact, 64 * nint(theme%fonts(FACE_MONO)%grid)) == 0
        end if
        if (len(path) == 0) call font_for(theme%fonts(min(face, FACE_MONO)), min(face, FACE_MONO), &
            size_px, theme%name, path, pixel, idx)
        k = nslots + 1
        nslots = k
        slots(k) = face_slot_t(face=face, px=size_px, size26=exact, epoch=slot_epoch, path=path, index=idx)
        slots(k)%ok = len(path) > 0
        if (slots(k)%ok) slots(k)%ok = font_open_file(slots(k)%font, path, size_px, idx)
        if (.not. slots(k)%ok) then
            call report_error("fortui_gui", "font", "cannot open '" // path // "'")
            k = 0
            return
        end if
        ! The fonts' own hinting, as FreeType applies it for the desktop's text.
        call font_set_hinting(slots(k)%font, .true.)
        slots(k)%mono = pixel .or. (theme%fonts(min(face, FACE_MONO))%pixel .and. .not. &
            (face == FACE_CELL .and. len_trim(cell_font_family) > 0))
        ! A named cell font is hinted fully (whole-pixel advances), others lightly.
        slots(k)%light = .not. slots(k)%mono .and. .not. (face == FACE_CELL .and. &
            len_trim(cell_font_family) > 0)
        call font_set_char_size(slots(k)%font, exact)
        slots(k)%height = slots(k)%font%height
        slots(k)%ascent = slots(k)%font%ascent
        ! Rows of cells begin on whole pixels, and so does every baseline.
        if (face == FACE_CELL) slots(k)%height = slots(k)%font%ascent + slots(k)%font%depth
    end function font_slot

    integer function cell_size26(px) result(size26)
        !! The cell font's size in 26.6 pixels: just what is asked for, as in
        !! other terminals, if it is a named one.
        real, intent(in) :: px
        size26 = 64 * face_px(FACE_CELL, px)
        if (len_trim(cell_font_family) > 0) size26 = max(64, int(64.0 * px))
    end function cell_size26

    integer function cell_slot(size26, bold, italic) result(k)
        !! The font of a grid's cells: the family of FACE_CELL in the face asked
        !! for, or its regular one with what is missing made up.
        integer, intent(in) :: size26
        logical, intent(in) :: bold, italic
        character(len=:), allocatable :: path
        integer :: regular, idx, j
        if (nslots >= size(slots) - 1) then ! room for this one and the regular one
            nslots = 0
            slot_epoch = slot_epoch + 1
        end if
        regular = font_slot(FACE_CELL, max(1, (size26 + 32) / 64), size26)
        k = regular
        if (regular == 0 .or. .not. (bold .or. italic)) return
        do j = 1, nslots
            if (slots(j)%face == FACE_CELL .and. slots(j)%size26 == size26 .and. &
                (slots(j)%bold .eqv. bold) .and. (slots(j)%italic .eqv. italic)) then
                k = j
                return
            end if
        end do
        k = nslots + 1
        nslots = k
        slots(k) = face_slot_t(face=FACE_CELL, px=slots(regular)%px, size26=size26, &
            epoch=slot_epoch, bold=bold, italic=italic, path=slots(regular)%path, index=slots(regular)%index, &
            mono=slots(regular)%mono, light=slots(regular)%light, height=slots(regular)%height, &
            ascent=slots(regular)%ascent)
        path = ""
        if (allocated(slots(regular)%font%sfnt%family) .and. .not. slots(regular)%mono) &
            call font_lookup(slots(regular)%font%sfnt%family, style_name(bold, italic), 0, path, index=idx)
        slots(k)%ok = len(path) > 0
        if (slots(k)%ok) slots(k)%ok = font_open_file(slots(k)%font, path, slots(k)%px, idx)
        slots(k)%own_face = slots(k)%ok
        if (.not. slots(k)%ok) slots(k)%ok = font_open_file(slots(k)%font, slots(k)%path, &
            slots(k)%px, slots(k)%index)
        if (.not. slots(k)%ok) then ! the regular one is open and stays
            nslots = k - 1
            k = regular
            return
        end if
        call font_set_hinting(slots(k)%font, .true.)
        call font_set_char_size(slots(k)%font, size26)
        call font_set_style(slots(k)%font, bold, italic)
    end function cell_slot

    pure function style_name(bold, italic) result(style)
        logical, intent(in) :: bold, italic
        character(len=:), allocatable :: style
        style = ""
        if (bold) style = "Bold"
        if (italic) style = trim(adjustl(style // " Italic"))
    end function style_name

    integer function run_slot(family, bold, italic, px) result(k)
        !! The font of a canvas run's family at `px` pixels: the same family
        !! that measured the layout (fortui_measure), unhinted, so glyphs sit
        !! where the fractional advances put them.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        integer, intent(in) :: px
        character(len=:), allocatable :: path, style, used
        integer :: idx, j
        do j = 1, nslots
            if (slots(j)%face == FACE_RUN .and. slots(j)%px == px .and. slots(j)%family == family &
                .and. (slots(j)%bold .eqv. bold) .and. (slots(j)%italic .eqv. italic)) then
                k = j
                if (.not. slots(j)%ok) k = 0
                return
            end if
        end do
        if (nslots == size(slots)) then
            nslots = 0
            slot_epoch = slot_epoch + 1
        end if
        used = ui_font_used(family, bold, italic)
        style = style_name(bold, italic)
        call font_lookup(used, style, 0, path, index=idx)
        if (len(path) == 0) call font_lookup(used, "", 0, path, index=idx)
        k = nslots + 1
        nslots = k
        slots(k) = face_slot_t(face=FACE_RUN, px=px, size26=64 * px, epoch=slot_epoch, family=family, bold=bold, &
            italic=italic)
        slots(k)%ok = len(path) > 0
        if (slots(k)%ok) slots(k)%ok = font_open_file(slots(k)%font, path, px, idx)
        if (.not. slots(k)%ok) then
            k = 0
            return
        end if
        call font_set_style(slots(k)%font, bold, italic)
        slots(k)%light = .true.
        slots(k)%height = slots(k)%font%height
        slots(k)%ascent = slots(k)%font%ascent
    end function run_slot

    integer function run_slot_near(family, bold, italic, exact_px) result(k)
        !! During an active zoom gesture, reuse the closest already-open font
        !! slot for (family, bold, italic) within 2x of `exact_px` so glyphs
        !! scale smoothly without wobbling or re-rasterizing every pixel step.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        real, intent(in) :: exact_px
        integer :: j, best
        real :: ratio, score, best_score
        best = 0
        best_score = huge(1.0)
        do j = 1, nslots
            if (slots(j)%face /= FACE_RUN .or. .not. slots(j)%ok) cycle
            if (slots(j)%family /= family .or. (slots(j)%bold .neqv. bold) .or. &
                (slots(j)%italic .neqv. italic)) cycle
            ratio = exact_px / real(max(1, slots(j)%px))
            if (ratio < 0.5 .or. ratio > 2.0) cycle
            score = abs(log(ratio))
            if (slots(j)%px < nint(exact_px)) score = score + 0.05
            if (score < best_score) then
                best_score = score
                best = j
            end if
        end do
        if (best > 0) then
            k = best
        else
            k = run_slot(family, bold, italic, max(3, nint(exact_px)))
        end if
    end function run_slot_near

    subroutine add_glyphs(self, str, x, base_f, slot, exact_px, smooth, colour, width, kern, scale, glyph, turn)
        !! Glyph quads of `str` with the pen starting at x on baseline `base_f`,
        !! with `kern` the face's pair kerning and `scale` the width of the
        !! characters, or the face's glyph `glyph` (an index) alone; `width`
        !! is the advance drawn, in pixels. When `smooth` is set (or
        !! `exact_px` differs materially from the slot's rasterized size), quads
        !! scale continuously with bilinear filtering so zooming never wobbles.
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: str
        real, intent(in) :: x, base_f, exact_px
        integer, intent(in) :: slot
        logical, intent(in) :: smooth
        integer(int32), intent(in) :: colour
        real, intent(out) :: width
        logical, intent(in), optional :: kern
        real, intent(in), optional :: scale
        integer, intent(in), optional :: glyph, turn
        integer :: pos, cp, g, pen26, adv26, left, w, base_i, prev, index, quarter
        real :: c(4), x0, y0, x1, y1, u0, v0, u1, v1, white(4), ratio, pen_f, units26, sx, xy(2, 4), ca, sa
        logical :: use_linear, kerned
        call unpack(colour, c)
        white = [1.0, 1.0, 1.0, c(4)]
        ratio = exact_px / real(max(1, slots(slot)%px))
        sx = 1.0
        if (present(scale)) sx = scale
        use_linear = smooth .or. abs(ratio - 1.0) > 0.02 .or. abs(sx - 1.0) > 0.001
        base_i = nint(base_f)
        kerned = .false.
        if (present(kern)) kerned = kern
        ! 26.6 pixels of one font unit at the slot's size
        units26 = 64.0 * real(slots(slot)%px) / real(max(1, slots(slot)%font%sfnt%units_per_em))
        pen26 = 0
        prev = -1
        pos = 1
        index = 0
        if (present(glyph)) index = glyph
        do while (pos <= len(str) .or. index > 0)
            if (index > 0) then
                ! glyph indices are kept in the atlas under negative keys
                cp = -index
                pos = len(str) + 1
                index = 0
                g = glyph_index(self, slot, cp)
                adv26 = nint(units26 * real(font_advance_units(slots(slot)%font, -cp)))
            else
                cp = next_codepoint(str, pos)
                g = glyph_index(self, slot, cp)
                call layout_metrics(slot, cp, adv26, left, w)
            end if
            if (kerned .and. prev >= 0) &
                pen26 = pen26 + nint(units26 * real(font_kerning_units(slots(slot)%font, prev, cp)))
            prev = cp
            pen_f = x + (real(pen26) / 64.0) * ratio * sx
            associate (e => self%glyphs(g))
                if (e%page > 0) then
                    if (use_linear) then
                        x0 = pen_f + real(e%left) * ratio * sx
                        y0 = base_f - real(e%top) * ratio
                        x1 = x0 + real(e%w) * ratio * sx
                        y1 = y0 + real(e%h) * ratio
                    else
                        x0 = real(nint(pen_f) + e%left)
                        y0 = real(base_i - e%top)
                        x1 = x0 + real(e%w)
                        y1 = y0 + real(e%h)
                    end if
                    u0 = real(e%x) / ATLAS
                    v0 = real(e%y) / self%pages(e%page)%height
                    u1 = real(e%x + e%w) / ATLAS
                    v1 = real(e%y + e%h) / self%pages(e%page)%height
                    xy = reshape([x0, y0, x1, y0, x1, y1, x0, y1], [2, 4])
                    ! a turned run: each corner turned clockwise about the run's start
                    quarter = 0
                    if (present(turn)) quarter = turn
                    if (quarter /= 0) then
                        ca = cos(quarter * acos(-1.0) / 180.0)
                        sa = sin(quarter * acos(-1.0) / 180.0)
                        xy = reshape([x + ca * (xy(1, :) - x) - sa * (xy(2, :) - base_f), &
                            base_f + sa * (xy(1, :) - x) + ca * (xy(2, :) - base_f)], [2, 4], order=[2, 1])
                    end if
                    call gfx_add_quad(self%list, self%clip, self%pages(e%page)%texture, &
                        use_linear, xy, reshape([u0, v0, u1, v0, u1, v1, u0, v1], [2, 4]), &
                        merge(white, c, e%colour))
                end if
            end associate
            pen26 = pen26 + adv26
        end do
        width = (real(pen26) / 64.0) * ratio * sx
    end subroutine add_glyphs

    subroutine record_until(self, frame, node, ox, oy, z, zooming, upto, r_done, p_done, u_done)
        !! A canvas's rectangles, paths and runs that came before part `upto`
        !! (its seq), in the order they came; r_done, p_done and u_done the
        !! last ones recorded.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(ui_node_t), intent(in) :: node
        real, intent(in) :: ox, oy, z
        logical, intent(in) :: zooming
        integer, intent(in) :: upto
        integer, intent(inout) :: r_done, p_done, u_done
        integer :: r_seq, p_seq, u_seq
        do
            r_seq = huge(1)
            p_seq = huge(1)
            u_seq = huge(1)
            if (r_done < node%rect_first + node%rect_count - 1) r_seq = frame%rects(r_done + 1)%seq
            if (p_done < node%path_first + node%path_count - 1) p_seq = frame%paths(p_done + 1)%seq
            if (u_done < node%run_first + node%run_count - 1) u_seq = frame%runs(u_done + 1)%seq
            if (min(r_seq, p_seq, u_seq) >= upto) exit
            if (r_seq < p_seq .and. r_seq < u_seq) then
                r_done = r_done + 1
                call record_rects(self, frame, r_done, r_done, ox, oy, z)
            else if (p_seq < u_seq) then
                p_done = p_done + 1
                call record_paths(self, frame, p_done, p_done, ox, oy, z)
            else
                u_done = u_done + 1
                call record_runs(self, frame, u_done, u_done, ox, oy, z, zooming)
            end if
        end do
    end subroutine record_until

    subroutine record_rects(self, frame, first, last, ox, oy, z)
        !! The frame's rectangles first to last at zoom z (pixels per world
        !! unit): page backgrounds, shading, rules.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: first, last
        real, intent(in) :: ox, oy, z
        integer :: j
        real :: c(4)
        do j = first, last
            associate (r => frame%rects(j))
                if (r%clip == 1) then
                    self%clip = intersect(self%canvas_clip, [nint(ox + r%x * z), nint(oy + r%y * z), &
                        nint(r%w * z), nint(r%h * z)])
                    cycle
                else if (r%clip == 2) then
                    self%clip = self%canvas_clip
                    cycle
                end if
                call unpack(r%rgba, c)
                call gfx_add_shape(self%list, self%clip, [ox + r%x * z, oy + r%y * z, &
                    max(1.0, r%w * z), max(1.0, r%h * z)], c, c, [0.0, 0.0, 0.0, 0.0])
            end associate
        end do
    end subroutine record_rects

    subroutine record_paths(self, frame, first, last, ox, oy, z)
        !! The frame's paths first to last at zoom z: fills as one rectangle
        !! per pixel row and span between edge crossings (even-odd), strokes
        !! as segments.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: first, last
        real, intent(in) :: ox, oy, z
        integer :: j, k, n, row, top, bottom, nx, a, b
        real :: c(4), s(4), yc, x0, y0, x1, y1
        real, allocatable :: px(:), py(:), cross(:)
        do j = first, last
            associate (p => frame%paths(j))
                n = p%count
                px = ox + frame%path_xy(1, p%first:p%first + n - 1) * z
                py = oy + frame%path_xy(2, p%first:p%first + n - 1) * z
                call unpack(p%fill, c)
                if (c(4) > 0.0 .and. n >= 3) then
                    allocate (cross(n))
                    top = floor(minval(py))
                    bottom = ceiling(maxval(py))
                    do row = top, bottom - 1
                        yc = row + 0.5
                        nx = 0
                        do k = 1, n
                            x0 = px(k)
                            y0 = py(k)
                            x1 = px(mod(k, n) + 1)
                            y1 = py(mod(k, n) + 1)
                            if ((y0 <= yc .and. y1 > yc) .or. (y1 <= yc .and. y0 > yc)) then
                                nx = nx + 1
                                cross(nx) = x0 + (yc - y0) / (y1 - y0) * (x1 - x0)
                            end if
                        end do
                        call sort_reals(cross(1:nx))
                        do a = 1, nx - 1, 2
                            b = a + 1
                            if (cross(b) - cross(a) <= 0.0) cycle
                            call gfx_add_shape(self%list, self%clip, [cross(a), real(row), &
                                cross(b) - cross(a), 1.0], c, c, [0.0, 0.0, 0.0, 0.0])
                        end do
                    end do
                    deallocate (cross)
                end if
                call unpack(p%stroke, s)
                if (s(4) > 0.0) then
                    do k = 1, merge(n, n - 1, p%closed)
                        call gfx_add_shape(self%list, self%clip, [px(k), py(k), px(mod(k, n) + 1), &
                            py(mod(k, n) + 1)], s, s, [0.0, max(1.0, p%width * z), 1.0, 0.0])
                    end do
                end if
            end associate
        end do
    end subroutine record_paths

    pure subroutine sort_reals(v)
        !! v in ascending order (insertion sort: a few crossings per row).
        real, intent(inout) :: v(:)
        integer :: i, k
        real :: t
        do i = 2, size(v)
            t = v(i)
            k = i - 1
            do while (k >= 1)
                if (v(k) <= t) exit
                v(k + 1) = v(k)
                k = k - 1
            end do
            v(k + 1) = t
        end do
    end subroutine sort_reals

    logical function run_zooming(self, z) result(zooming)
        !! Whether the canvas's zoom z is still changing (runs then take the
        !! nearest cached size).
        type(gui_backend_t), intent(inout) :: self
        real, intent(in) :: z
        double precision :: now
        now = real(win_time(), kind(1.0d0))
        if (self%last_run_z > 0.0 .and. abs(z - self%last_run_z) > 1.0e-4 * max(1.0, z)) then
            self%zoom_settled_at = now + 0.12d0
        end if
        self%last_run_z = z
        zooming = self%zoom_settled_at > 0d0 .and. now < self%zoom_settled_at
    end function run_zooming

    subroutine record_runs(self, frame, first, last, ox, oy, z, zooming)
        !! The frame's runs first to last at zoom z (pixels per world unit).
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: first, last
        real, intent(in) :: ox, oy, z
        logical, intent(in) :: zooming
        integer :: j, slot
        real :: c(4), width, thick, exact_px, base_f
        do j = first, last
            associate (r => frame%runs(j))
                exact_px = r%size * z
                if (exact_px < 3.0) cycle
                base_f = oy + r%y * z
                if (r%turn == 0 .and. (base_f + exact_px < real(self%clip(2)) .or. &
                    base_f - 2.0 * exact_px > real(self%clip(2) + self%clip(4)))) cycle
                if (len_trim(r%family) == 0) then
                    slot = merge(FACE_STRONG, FACE_REGULAR, r%bold)
                    slot = font_slot(slot, face_px(slot, exact_px))
                else if (zooming) then
                    slot = run_slot_near(r%family, r%bold, r%italic, exact_px)
                else
                    slot = run_slot(r%family, r%bold, r%italic, nint(exact_px))
                end if
                if (slot == 0) cycle
                call add_glyphs(self, r%text, ox + r%x * z, base_f, slot, exact_px, zooming, &
                    r%rgba, width, r%kern, r%scale, r%glyph, r%turn)
                if ((r%underline .or. r%strike) .and. r%turn == 0) then
                    call unpack(r%rgba, c)
                    thick = max(1.0, exact_px / 16.0)
                    if (r%underline) call gfx_add_shape(self%list, self%clip, [ox + r%x * z, &
                        base_f + max(1.0, 0.12 * exact_px), width, thick], c, c, &
                        [0.0, 0.0, 0.0, 0.0])
                    if (r%strike) call gfx_add_shape(self%list, self%clip, [ox + r%x * z, &
                        base_f - 0.28 * exact_px, width, thick], c, c, [0.0, 0.0, 0.0, 0.0])
                end if
            end associate
        end do
    end subroutine record_runs

    subroutine pick(slot, cp, which)
        !! Which font draws a code point or a cell's cluster of them: 0 the
        !! slot's own (also for characters no font has), else one of
        !! shared_fonts, ready for the slot. A family's regular face stands in
        !! for a bold or italic one that lacks it, the emoji font for the
        !! slot's own where a picture is meant.
        integer, intent(in) :: slot, cp
        integer, intent(out) :: which
        integer :: order(size(FALLBACK_FAMILIES)), j, k, first
        logical :: styled, emoji
        character(len=:), allocatable :: path
        which = 0
        first = cp
        emoji = .false.
        if (cp >= 768) then
            emoji = cluster_is_emoji(cp)
            first = first_point(cp)
        end if
        if (.not. emoji .and. font_has(slots(slot)%font, first)) return
        associate (s => slots(slot))
            styled = s%bold .or. s%italic
            if (s%regular == UNTRIED) then
                s%regular = 0
                if (s%own_face) s%regular = shared_font(s%path, s%index)
            end if
            if (.not. emoji .and. has(s%regular)) return
            order = [(j, j = 1, size(order))]
            if (allocated(s%font%sfnt%family)) then
                if (is_mono_name(s%font%sfnt%family)) order = AFTER_MONO
            end if
            if (emoji) order = [EMOJI_FAMILY, pack(order, order /= EMOJI_FAMILY)]
            if (is_icon(cp)) order = cshift(order, FIRST_ICONS - 1)
            do j = 1, size(order)
                do k = merge(1, 2, styled), 2
                    if (s%fallback(k, order(j)) == UNTRIED) s%fallback(k, order(j)) = &
                        family_font(order(j), k == 1)
                    if (has(s%fallback(k, order(j)))) return
                end do
            end do
        end associate
    contains
        integer function family_font(family, in_style) result(f)
            integer, intent(in) :: family
            logical, intent(in) :: in_style
            integer :: idx
            f = 0
            if (in_style) then
                call font_lookup(trim(FALLBACK_FAMILIES(family)), style_name(slots(slot)%bold, &
                    slots(slot)%italic), 0, path, index=idx)
            else
                call font_lookup(trim(FALLBACK_FAMILIES(family)), "", 0, path, index=idx)
            end if
            if (len(path) > 0) f = shared_font(path, idx)
        end function family_font

        logical function has(f)
            integer, intent(in) :: f
            has = .false.
            if (f <= 0) return
            has = font_has(shared_fonts(f)%font, first)
            if (.not. has) return
            which = f
            associate (t => shared_fonts(f), s => slots(slot))
                if (t%size26 /= s%size26) call font_set_char_size(t%font, s%size26)
                t%size26 = s%size26
                if ((t%bold .neqv. s%bold) .or. (t%italic .neqv. s%italic)) &
                    call font_set_style(t%font, s%bold, s%italic)
                t%bold = s%bold
                t%italic = s%italic
            end associate
        end function has
    end subroutine pick

    pure integer function first_point(cell) result(cp)
        integer, intent(in) :: cell
        integer, allocatable :: p(:)
        p = cluster_points(cell)
        cp = p(1)
    end function first_point

    integer function shared_font(path, index) result(f)
        !! The fallback font of a file, read when first asked for; 0 if it cannot be.
        character(len=*), intent(in) :: path
        integer, intent(in) :: index
        integer :: k
        f = 0
        if (.not. allocated(shared_fonts)) allocate (shared_fonts(8 * size(FALLBACK_FAMILIES)))
        do k = 1, nshared
            if (shared_fonts(k)%index /= index .or. shared_fonts(k)%path /= path) cycle
            if (shared_fonts(k)%ok) f = k
            return
        end do
        if (nshared == size(shared_fonts)) return
        nshared = nshared + 1
        associate (t => shared_fonts(nshared))
            t%path = path
            t%index = index
            t%size26 = 64
            t%ok = font_open_file(t%font, path, 1, index)
            if (.not. t%ok) return
            call font_set_hinting(t%font, .true.)
        end associate
        f = nshared
    end function shared_font

    pure logical function is_mono_name(family) result(mono)
        !! Whether a family is one for code, by its name, as fontconfig guesses.
        character(len=*), intent(in) :: family
        character(len=*), parameter :: MARKS(9) = [character(len=7) :: "Mono", "Courier", "Consol", &
            "consol", "Code", "Fixed", "Menlo", "Monaco", "mono"]
        integer :: k
        mono = .false.
        do k = 1, size(MARKS)
            mono = mono .or. index(family, trim(MARKS(k))) > 0
        end do
    end function is_mono_name

    pure logical function is_icon(cp)
        !! Private use areas, where Nerd Fonts have their icons.
        integer, intent(in) :: cp
        is_icon = (cp >= int(z'E000') .and. cp <= int(z'F8FF')) .or. &
            (cp >= int(z'F0000') .and. cp <= int(z'10FFFD'))
    end function is_icon

    integer function advance_of(slot, cp) result(adv)
        integer, intent(in) :: slot, cp
        integer :: which
        call pick(slot, cp, which)
        if (which == 0) then
            adv = font_advance(slots(slot)%font, cp)
        else
            adv = font_advance(shared_fonts(which)%font, cp)
        end if
    end function advance_of

    subroutine layout_metrics(slot, cp, adv26, left, width)
        !! A code point's advance (26.6) and ink box in the font that draws it.
        integer, intent(in) :: slot, cp
        integer, intent(out) :: adv26, left, width
        integer :: which
        if (cp >= 0 .and. cp <= 255) then
            if (slots(slot)%known(cp)) then
                adv26 = slots(slot)%adv26(cp)
                left = slots(slot)%ink_left(cp)
                width = slots(slot)%ink_width(cp)
                return
            end if
        end if
        call pick(slot, cp, which)
        if (which == 0) then
            adv26 = font_advance26(slots(slot)%font, cp, slots(slot)%light)
            call font_glyph_box(slots(slot)%font, cp, left, width)
        else
            adv26 = font_advance26(shared_fonts(which)%font, cp, slots(slot)%light)
            call font_glyph_box(shared_fonts(which)%font, cp, left, width)
        end if
        if (cp >= 0 .and. cp <= 255) then
            slots(slot)%known(cp) = .true.
            slots(slot)%adv26(cp) = adv26
            slots(slot)%ink_left(cp) = left
            slots(slot)%ink_width(cp) = width
        end if
    end subroutine layout_metrics

    subroutine line_extent(slot, s, width, xstart)
        !! SDL_ttf's measure of a line: from the leftmost ink (at most the origin)
        !! to the rightmost ink or the pen's end, and the shift that keeps ink
        !! left of the origin visible.
        integer, intent(in) :: slot
        character(*), intent(in) :: s
        integer, intent(out) :: width, xstart
        integer :: pos, cp, pen26, adv26, left, w, x, minx, maxx
        minx = 0
        maxx = 0
        pen26 = 0
        pos = 1
        do while (pos <= len(s))
            cp = next_codepoint(s, pos)
            call layout_metrics(slot, cp, adv26, left, w)
            x = floor26(pen26) + left
            minx = min(minx, x)
            maxx = max(maxx, x + w)
            pen26 = pen26 + adv26
        end do
        maxx = max(maxx, floor26(pen26))
        width = maxx - minx
        xstart = max(0, -minx)
    end subroutine line_extent

    pure integer function floor26(v)
        integer, intent(in) :: v
        floor26 = (v - modulo(v, 64)) / 64
    end function floor26

    subroutine gb_metrics(self)
        class(gui_backend_t), intent(inout) :: self
        measuring = .true.
        px_scale = self%scale
        if (slots_theme /= slots_key()) then
            nslots = 0
            slot_epoch = slot_epoch + 1
            slots_theme = slots_key()
        end if
        call release_pages(self)
        if (theme%kind == STYLE_NATIVE) then
            ! The controls take the theme's appearance: the system's, or fixed.
            if (theme_follows_desktop()) then
                call appkit_appearance(0_c_int)
            else
                call appkit_appearance(merge(2_c_int, 1_c_int, theme%dark))
            end if
            ! The system's controls draw the text, so the layout measures with them.
            call text_use_measurement(native_width, native_advance, theme%line_factor)
        else
            call text_use_measurement(measure_width, measure_advance, theme%line_factor)
        end if
        call text_use_cell_measure(measure_cell)
    end subroutine gb_metrics

    real function native_width(s, size, style) result(w)
        character(*), intent(in) :: s
        real, intent(in) :: size
        integer, intent(in) :: style
        w = 0.0
        if (len(s) > 0) w = real(appkit_text_width(s, int(len(s), c_long), real(size, c_double), &
            int(style, c_int)))
    end function native_width

    real function native_advance(cp, size, style) result(adv)
        integer, intent(in) :: cp, style
        real, intent(in) :: size
        adv = native_width(utf8_encode(cp), size, style)
    end function native_advance

    subroutine measure_cell(size, width, height)
        !! The cell font's advance of "M" at the exact size, and ascent plus
        !! descent, each in whole pixels.
        real, intent(in) :: size
        real, intent(out) :: width, height
        integer :: k
        width = 0.5 * size
        height = 1.25 * size
        if (.not. measuring) return
        k = cell_slot(cell_size26(size * px_scale), .false., .false.)
        if (k == 0) return
        associate (font => slots(k)%font)
            if (font%sfnt%outlines) then
                width = real(font_advance_units(font, font_glyph_index(font, iachar("M")))) * &
                    real(slots(k)%size26) / real(64 * max(1, font%sfnt%units_per_em))
            else
                width = real(font_advance(font, iachar("M")))
            end if
        end associate
        width = real(max(1, nint(width))) / px_scale
        height = real(slots(k)%height) / px_scale
    end subroutine measure_cell

    real function measure_width(s, size, style) result(w)
        character(*), intent(in) :: s
        real, intent(in) :: size
        integer, intent(in) :: style
        integer :: k, face, width, xstart
        w = 0.0
        if (.not. measuring .or. len(s) == 0) return
        face = paint_face(style)
        k = font_slot(face, face_px(face, size * px_scale))
        if (k == 0) return
        call line_extent(k, s, width, xstart)
        w = real(width) / px_scale
    end function measure_width

    real function measure_advance(cp, size, style) result(adv)
        integer, intent(in) :: cp, style
        real, intent(in) :: size
        integer :: k, face
        adv = 0.0
        if (.not. measuring) return
        face = paint_face(style)
        k = font_slot(face, face_px(face, size * px_scale))
        if (k == 0) return
        adv = real(advance_of(k, cp)) / px_scale
    end function measure_advance

    integer function next_codepoint(s, pos) result(cp)
        !! The UTF-8 character at s(pos:), advancing pos (bad bytes count as one).
        character(*), intent(in) :: s
        integer, intent(inout) :: pos
        integer :: b, n, k
        b = iachar(s(pos:pos))
        if (b < 128) then
            cp = b
            n = 1
        else if (b >= 240) then
            cp = iand(b, 7)
            n = 4
        else if (b >= 224) then
            cp = iand(b, 15)
            n = 3
        else if (b >= 192) then
            cp = iand(b, 31)
            n = 2
        else
            cp = 65533
            pos = pos + 1
            return
        end if
        if (pos + n - 1 > len(s)) then
            cp = 65533
            pos = len(s) + 1
            return
        end if
        do k = 1, n - 1
            cp = ior(ishft(cp, 6), iand(iachar(s(pos + k:pos + k)), 63))
        end do
        pos = pos + n
    end function next_codepoint

    ! --- glyph atlas ------------------------------------------------------------------------------------

    integer function glyph_index(self, slot, cp) result(g)
        !! The atlas entry of a glyph, rendered and placed when first drawn.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: slot, cp
        type(glyph_t) :: gl
        integer(int8), allocatable :: rgba(:, :, :)
        integer :: which
        logical :: found
        g = placed_glyph(self, glyph_entry_t(slot=slot, cp=cp, epoch=slots(slot)%epoch))
        if (g > 0) return
        if (cp < 0) then
            found = font_glyph_at(slots(slot)%font, -cp, gl)
        else
            call pick(slot, cp, which)
            if (which == 0) then
                found = font_glyph(slots(slot)%font, cp, gl)
            else
                found = font_glyph(shared_fonts(which)%font, cp, gl)
            end if
        end if
        g = glyph_entry(self, slot, cp, 0, gl, slots(slot)%mono)
    end function glyph_index

    integer function glyph_entry(self, slot, cp, cells, gl, crisp) result(g)
        !! Places a rendered glyph in the atlas; crisp: without grey edges.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: slot, cp, cells
        type(glyph_t), intent(in) :: gl
        logical, intent(in) :: crisp
        integer(int8), allocatable :: rgba(:, :, :)
        allocate (rgba(4, gl%width, gl%height))
        if (gl%width > 0 .and. gl%height > 0) then
            if (gl%colour) then
                rgba = gl%rgba
            else
                rgba(1:3, :, :) = -1_int8
                if (crisp) then
                    rgba(4, :, :) = merge(-1_int8, 0_int8, iand(int(gl%alpha), 255) >= 128)
                else
                    rgba(4, :, :) = gl%alpha
                end if
            end if
        end if
        g = new_glyph(self, glyph_entry_t(slot=slot, cp=cp, epoch=slots(slot)%epoch, w=gl%width, &
            h=gl%height, left=gl%left, top=gl%top, cells=cells, colour=gl%colour), rgba)
    end function glyph_entry

    integer function cell_glyph(self, slot, cell, cells, cw, ch) result(g)
        !! The atlas entry of what a cell shows: the characters the cell font
        !! has as they are, those of other fonts and icons within `cells` cells
        !! of cw x ch pixels, so that they neither touch their neighbours nor
        !! are cut off.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: slot, cell, cells, cw, ch
        type(glyph_t) :: gl, mark
        integer, allocatable :: p(:)
        integer :: which, k, width, base
        logical :: wide
        g = placed_glyph(self, glyph_entry_t(slot=slot, cp=cell, epoch=slots(slot)%epoch, cells=cells))
        if (g > 0) return
        p = cluster_points(cell)
        base = slots(slot)%ascent + nint(0.5 * real(ch - slots(slot)%height)) ! as text_base
        call pick(slot, cell, which)
        if (which == 0 .and. .not. is_icon(cell)) then
            if (.not. font_glyph(slots(slot)%font, p(1), gl)) gl = glyph_t()
        else
            wide = char_width(p(1)) == 2 .or. cluster_is_emoji(cell)
            width = cells * cw
            if (cells == 2 .and. .not. wide) width = width - max(1, cw / 6) ! apart from the next
            call fitted_glyph(slot, which, p, width, ch, base, wide, gl)
        end if
        if (.not. allocated(gl%alpha) .and. .not. gl%colour) allocate (gl%alpha(0, 0))
        if (.not. cluster_is_emoji(cell)) then
            do k = 2, size(p)
                call pick(slot, p(k), which)
                if (which == 0) then
                    if (.not. font_has(slots(slot)%font, p(k))) cycle
                    if (.not. font_glyph(slots(slot)%font, p(k), mark)) cycle
                else
                    if (.not. font_glyph(shared_fonts(which)%font, p(k), mark)) cycle
                end if
                call add_mark(gl, mark, base, base - ch)
            end do
        end if
        g = glyph_entry(self, slot, cell, cells, gl, slots(slot)%mono .and. which == 0)
    end function cell_glyph

    subroutine fitted_glyph(slot, which, p, width, height, base, wide, gl)
        !! A glyph of a fallback font (which > 0) or the slot's own, no larger
        !! than width x height and inside a cell with the baseline `base` below
        !! its top.
        integer, intent(in) :: slot, which, p(:), width, height, base
        logical, intent(in) :: wide
        type(glyph_t), intent(out) :: gl
        ! The square of East Asian characters above and below the baseline, em.
        real, parameter :: SQUARE_TOP = 0.86, SQUARE_BOTTOM = 0.10
        integer :: size26, try, pen, above, below
        logical :: found
        real :: shrink
        size26 = slots(slot)%size26
        if (which > 0 .and. wide) size26 = min(size26, int(64.0 * real(height) / (SQUARE_TOP + SQUARE_BOTTOM)))
        do try = 1, 4
            if (which == 0) then
                found = draw(slots(slot)%font)
                exit
            end if
            if (shared_fonts(which)%size26 /= size26) call font_set_char_size(shared_fonts(which)%font, size26)
            shared_fonts(which)%size26 = size26
            found = draw(shared_fonts(which)%font)
            if (.not. found .or. gl%width == 0 .or. gl%height == 0) return
            if (wide .and. .not. gl%colour) exit
            if (gl%width <= width .and. gl%height <= height) exit
            shrink = min(real(width) / real(gl%width), real(height) / real(gl%height))
            size26 = max(64, int(real(size26) * shrink) - merge(0, 16, try == 1))
        end do
        if (gl%width == 0 .or. gl%height == 0) return
        if (gl%colour) then
            gl%left = (width - gl%width) / 2
            gl%top = base - (height - gl%height) / 2
            return
        end if
        if (wide) then ! all on one line, whatever the ink of each
            pen = (width - nint(real(size26) / 64.0)) / 2
            gl%left = gl%left + max(0, pen)
            above = nint(SQUARE_TOP * real(size26) / 64.0)
            below = nint(SQUARE_BOTTOM * real(size26) / 64.0)
            if (above > base) then
                gl%top = gl%top - (above - base)
            else
                gl%top = gl%top + max(0, base + below - height)
            end if
        end if
        gl%left = max(0, min(gl%left, width - gl%width))
        gl%top = min(base, max(gl%top, base + gl%height - height))
    contains
        logical function draw(font)
            type(font_t), intent(in) :: font
            integer :: glyph
            glyph = 0
            if (size(p) > 1) glyph = font_sequence_glyph(font, p)
            if (glyph > 0) then
                draw = font_glyph_at(font, glyph, gl)
            else
                draw = font_glyph(font, p(1), gl)
            end if
        end function draw
    end subroutine fitted_glyph

    subroutine add_mark(gl, mark, highest, lowest)
        !! Paints a combining mark over a glyph: centred on it, and above it if
        !! it is a mark above, between the edges of the row.
        type(glyph_t), intent(inout) :: gl
        type(glyph_t), intent(in) :: mark
        integer, intent(in) :: highest, lowest
        type(glyph_t) :: both
        integer :: left, top, x0, x1, y0, y1, i, j
        if (gl%colour .or. mark%colour .or. mark%width == 0 .or. mark%height == 0) return
        if (gl%width == 0) return
        left = gl%left + (gl%width - mark%width) / 2
        top = mark%top
        if (top - mark%height > 0 .and. top - mark%height > gl%top / 2) &
            top = max(top, gl%top + 1 + mark%height)
        top = min(highest, max(top, lowest + mark%height))
        x0 = min(gl%left, left)
        x1 = max(gl%left + gl%width, left + mark%width)
        y0 = max(gl%top, top)
        y1 = min(gl%top - gl%height, top - mark%height)
        both = gl
        both%left = x0
        both%top = y0
        both%width = x1 - x0
        both%height = y0 - y1
        deallocate (both%alpha)
        allocate (both%alpha(both%width, both%height), source=0_int8)
        i = gl%left - x0
        j = y0 - gl%top
        both%alpha(i + 1:i + gl%width, j + 1:j + gl%height) = gl%alpha
        i = left - x0
        j = y0 - top
        associate (part => both%alpha(i + 1:i + mark%width, j + 1:j + mark%height))
            part = int(max(iand(int(part), 255), iand(int(mark%alpha), 255)), int8)
        end associate
        gl = both
    end subroutine add_mark

    integer function box_index(self, cp, w, h) result(g)
        !! The atlas entry of a line, block or mosaic filling a w x h cell.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: cp, w, h
        integer(int8) :: rgba(4, w + 2 * box_margin(cp, w), h)
        type(glyph_entry_t) :: entry
        entry = glyph_entry_t(slot=0, cp=cp, w=size(rgba, 2), h=h, left=-box_margin(cp, w))
        g = placed_glyph(self, entry)
        if (g > 0) return
        rgba(1:3, :, :) = -1_int8
        rgba(4, :, :) = box_coverage(cp, w, h)
        g = new_glyph(self, entry, rgba)
    end function box_index

    integer function placed_glyph(self, key) result(g)
        !! The entry of a slot and code point (slot 0: and size), 0 if there is none.
        type(gui_backend_t), intent(inout) :: self
        type(glyph_entry_t), intent(in) :: key
        g = self%recent(recent_at(key))
        if (g > 0) then
            if (same(self%glyphs(g))) return
        end if
        do g = self%nglyphs, 1, -1
            if (same(self%glyphs(g))) exit
        end do
        if (g > 0) self%recent(recent_at(key)) = g
    contains
        pure logical function same(e)
            type(glyph_entry_t), intent(in) :: e
            same = e%cp == key%cp .and. e%slot == key%slot .and. e%epoch == key%epoch .and. &
                e%cells == key%cells
            if (key%slot == 0) same = same .and. e%w == key%w .and. e%h == key%h
        end function same
    end function placed_glyph

    pure integer function recent_at(key) result(at)
        type(glyph_entry_t), intent(in) :: key
        at = modulo(key%cp + 331 * key%slot + 1777 * key%cells, RECENT)
    end function recent_at

    integer function new_glyph(self, entry, rgba) result(g)
        type(gui_backend_t), intent(inout) :: self
        type(glyph_entry_t), intent(in) :: entry
        integer(int8), intent(in) :: rgba(:, :, :)
        type(glyph_entry_t), allocatable :: grown(:)
        integer :: page, x, y
        if (self%nglyphs == size(self%glyphs)) then
            allocate (grown(2 * size(self%glyphs)))
            grown(1:self%nglyphs) = self%glyphs(1:self%nglyphs)
            call move_alloc(grown, self%glyphs)
        end if
        g = self%nglyphs + 1
        self%nglyphs = g
        self%glyphs(g) = entry
        self%recent(recent_at(entry)) = g
        if (entry%w == 0 .or. entry%h == 0) return
        call place(self, entry%w, entry%h, page, x, y)
        if (page == 0) return
        self%glyphs(g)%page = page
        self%glyphs(g)%x = x
        self%glyphs(g)%y = y
        call texture_update(self, self%pages(page)%texture, x, y, rgba)
    end function new_glyph

    subroutine place(self, w, h, page, x, y)
        !! Shelf packing over atlas pages, a new page when the last is full.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: w, h
        integer, intent(out) :: page, x, y
        type(page_t), allocatable :: grown(:)
        integer(int8), allocatable :: blank(:, :, :)
        integer :: height
        page = 0
        if (w + 2 > ATLAS .or. h + 2 > ATLAS) return
        if (self%npages > 0) then
            associate (p => self%pages(self%npages))
                if (p%cursor_x + w + 1 > ATLAS) then
                    p%shelf_y = p%shelf_y + p%shelf_h + 1
                    p%shelf_h = 0
                    p%cursor_x = 0
                end if
                if (p%shelf_y + h + 1 <= p%height) then
                    page = self%npages
                    x = p%cursor_x
                    y = p%shelf_y
                    p%cursor_x = p%cursor_x + w + 1
                    p%shelf_h = max(p%shelf_h, h)
                    return
                end if
            end associate
        end if
        if (self%npages == size(self%pages)) then
            allocate (grown(2 * size(self%pages)))
            grown(1:self%npages) = self%pages(1:self%npages)
            call move_alloc(grown, self%pages)
        end if
        height = ATLAS_FIRST
        if (self%npages > 0) height = min(ATLAS, 2 * self%pages(self%npages)%height)
        height = max(height, h + 2)
        self%npages = self%npages + 1
        page = self%npages
        self%pages(page) = page_t(texture=texture_create(self, ATLAS, height), height=height)
        ! Initialize atlas to white-transparent so bilinear edge filtering has no dark fringe.
        allocate (blank(4, ATLAS, height))
        blank(1:3, :, :) = -1_int8
        blank(4, :, :) = 0_int8
        call texture_update(self, self%pages(page)%texture, 0, 0, blank)
        x = 0
        y = 0
        self%pages(page)%cursor_x = w + 1
        self%pages(page)%shelf_h = h
    end subroutine place

    subroutine release_pages(self)
        type(gui_backend_t), intent(inout) :: self
        integer :: k
        if (.not. allocated(self%pages)) return
        do k = 1, self%npages
            call texture_release(self, self%pages(k)%texture)
        end do
        self%npages = 0
        self%nglyphs = 0
        self%nicons = 0
        self%recent = 0
        if (.not. allocated(self%grids)) return
        do k = 1, size(self%grids)
            call drop_rows(self, self%grids(k))
        end do
    end subroutine release_pages

    subroutine drop_rows(self, grid)
        type(gui_backend_t), intent(inout) :: self
        type(cell_grid_t), intent(inout) :: grid
        integer :: r
        if (.not. allocated(grid%rows)) return
        do r = 1, size(grid%rows)
            if (grid%rows(r)%piece > 0) call gfx_piece_release(self%list, grid%rows(r)%piece)
        end do
        deallocate (grid%rows)
    end subroutine drop_rows

    ! --- renderer resources (GPU, else CPU) --------------------------------------------------------------

    integer function texture_create(self, w, h) result(id)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: w, h
        if (self%gpu) then
            id = gpu_texture_create(self%dev, w, h)
        else
            id = cpu_texture_create(self%cpu, w, h)
        end if
    end function texture_create

    subroutine texture_update(self, id, x, y, rgba)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: id, x, y
        integer(int8), intent(in) :: rgba(:, :, :)
        if (id == 0) return
        if (self%gpu) then
            call gpu_texture_update(self%dev, id, x, y, rgba)
        else
            call cpu_texture_update(self%cpu, id, x, y, rgba)
        end if
    end subroutine texture_update

    subroutine texture_release(self, id)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: id
        if (id == 0) return
        if (self%gpu) then
            call gpu_texture_release(self%dev, id)
        else
            call cpu_texture_release(self%cpu, id)
        end if
    end subroutine texture_release

    subroutine layer_set(self, id, data, count)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: id, count
        real(c_float), intent(in) :: data(:, :)
        if (self%gpu) then
            call gpu_layer_set(self%dev, id, data, count)
        else
            call cpu_layer_set(self%cpu, id, data, count)
        end if
    end subroutine layer_set

    subroutine layer_release(self, id)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: id
        if (self%gpu) then
            call gpu_layer_release(self%dev, id)
        else
            call cpu_layer_release(self%cpu, id)
        end if
    end subroutine layer_release

    ! --- frame -----------------------------------------------------------------------------------------------

    subroutine gb_present(self, frame, store)
        class(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(canvas_store_t), intent(in), target :: store
        real :: bg(4)
        integer :: k
        logical :: only
        self%presents = self%presents + 1
        if (.not. self%active .or. self%close_requested) return
        ! Nobody sees it. WIN_EV_EXPOSE asks for the picture later.
        if (self%win%hidden .and. .not. self%offscreen) return
        self%frame_no = modulo(self%frame_no + 1, 2**30)
        measuring = .true.
        px_scale = self%scale
        call self%canvas%sync(store)
        call sync_layers(self, store)
        if (self%own_background) then
            call paint_frame(frame, self%scale, real(self%pw), real(self%ph), self%paint, &
                self%background)
        else
            call paint_frame(frame, self%scale, real(self%pw), real(self%ph), self%paint)
        end if
        call unpack(self%paint%background, bg)
        if (.not. self%offscreen .and. allocated(frame%menu_spec)) then
            if (len(frame%menu_spec) > 0 .and. frame%menu_spec /= self%menu_spec) then
                if (win_set_menu(self%win, frame%menu_spec)) continue
                self%menu_spec = frame%menu_spec
            end if
        end if
        if (.not. self%offscreen) then
            if (any(abs(bg(1:3) - self%window_bg) > 1.0e-3)) then
                call win_set_background(self%win, bg(1:3))
                self%window_bg = bg(1:3)
            end if
        end if
        ! The system's controls showing the whole frame: nothing to raster.
        only = .false.
        if (.not. self%offscreen) only = native_only(self, frame)
        self%is_native_only = only
        if (only .and. self%gpu .and. self%gpu_drawn) then
            ! the GPU's layer lies under the system's controls: see-through
            call gfx_list_reset(self%list, self%pw, self%ph, [0.0, 0.0, 0.0, 0.0])
            if (gpu_render(self%dev, self%list)) self%gpu_drawn = .false.
        end if
        if (.not. only) then
            call gfx_list_reset(self%list, self%pw, self%ph, bg)
            self%clip = [0, 0, self%pw, self%ph]
            self%clip_depth = 0
            do k = 1, self%paint%n
                call record(self, frame, store, k)
            end do
            if (self%zoom_settled_at > 0d0) then
                if (self%wake_in < 0.0) then
                    self%wake_in = real(max(0d0, self%zoom_settled_at - real(win_time(), kind(1.0d0))))
                else
                    self%wake_in = min(self%wake_in, &
                        real(max(0d0, self%zoom_settled_at - real(win_time(), kind(1.0d0)))))
                end if
            end if
            call show_list(self)
        end if
        if (.not. self%offscreen) then
            self%drawn = .true.
            if (self%show_pending) then
                self%show_pending = .false.
                call win_set_visible(self%win, .true.)
            end if
            call win_set_cursor(self%win, gui_frame_cursor(frame))
            call win_flush(self%win)
        end if
    end subroutine gb_present

    subroutine show_list(self)
        type(gui_backend_t), intent(inout) :: self
        if (self%gpu) then
            self%gpu_drawn = .true.
            if (.not. gpu_render(self%dev, self%list)) then
                self%redraw = .true.
                self%retry_delay = min(1.0, max(1.0 / 60.0, 2.0 * self%retry_delay))
            else
                self%retry_delay = 0.0
#ifdef __APPLE__
                if (self%shows_pixels) call win_present_pixels(self%win, reshape([integer(c_int8_t) ::], [4, 0, 0]))
                self%shows_pixels = .false.
#endif
            end if
        else
            self%shows_pixels = .true.
            call show_painted(self)
#ifndef _WIN32
            if (self%card%is_wanted .and. c_associated(self%win%conn) .and. &
                .not. (self%gpu_asked .or. self%cpu_only)) call open_gpu(self)
#endif
        end if
    end subroutine show_list

    subroutine show_painted(self)
        !! Without a copy where the window lends the memory that it shows.
        type(gui_backend_t), intent(inout) :: self
        type(c_ptr) :: place
        logical :: is_lent
        is_lent = .false.
        if (.not. self%offscreen) is_lent = win_lends_frames(self%win)
        if (is_lent) then
            associate (w => self%list%width, h => self%list%height)
                call cpu_find_changes(self%cpu, self%list, .not. win_has_frame(self%win, w, h))
                call win_frame_place(self%win, w, h, self%cpu%areas(:, :self%cpu%nareas), place)
            end associate
            if (.not. c_associated(place)) return
            call card_paint(self%card, self%cpu, self%list, place)
            call win_frame_done(self%win)
            return
        end if
        if (.not. self%offscreen) then
            if (win_takes_strips(self%win)) then
                call show_strips(self)
                return
            end if
        end if
        call card_render(self%card, self%cpu, self%list)
        if (.not. self%offscreen) call win_present_pixels(self%win, self%card%rgba, &
            self%cpu%areas(:, :self%cpu%nareas))
    end subroutine show_painted

    subroutine show_strips(self)
        !! Each row of tiles goes to the screen while it is in the cache.
        type(gui_backend_t), intent(inout) :: self
        integer(int8), pointer, contiguous :: pixels(:, :, :)
        integer :: row
        associate (w => self%list%width, h => self%list%height, cpu => self%cpu)
            call cpu_find_changes(cpu, self%list, .not. win_has_frame(self%win, w, h))
            if (cpu%nareas == 0) return
            if (card_paints(self%card, cpu, self%list, pixels)) then
                call win_present_pixels(self%win, pixels, cpu%areas(:, :cpu%nareas))
                return
            end if
            do row = 1, (h - 1) / TILE + 1
                call cpu_paint_strip(cpu, self%list, row, pixels)
                call win_show_strip(self%win, pixels, TILE * (row - 1), cpu%areas(:, :cpu%nareas))
            end do
        end associate
    end subroutine show_strips

    logical function gb_present_news(self, store) result(is_shown)
        !! What was drawn stays as it is, only the textures of changed images
        !! are newer. An image that shrinks is drawn from halved copies, which
        !! only a whole frame renews.
        class(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        type(ui_layer_ref_t) :: ref
        logical :: attributes, indices
        integer :: k
        is_shown = .false.
        if (.not. self%active .or. self%close_requested .or. self%redraw) return
        if (self%is_native_only .or. self%presents == 0) return
        if (self%win%hidden .and. .not. self%offscreen) return
        if (self%list%width /= self%pw .or. self%list%height /= self%ph) return
        do k = 1, min(size(store%layers), size(self%layers))
            if (.not. is_news(self%layers(k), store%layers(k))) cycle
            if (any(self%layers(k)%mip /= 0) .or. self%layers(k)%texture == 0) return
        end do
        do k = 1, min(size(store%layers), size(self%layers))
            if (.not. is_news(self%layers(k), store%layers(k))) cycle
            ref = store%ref(k)
            call self%canvas%layer(ref, .false., attributes, indices)
            call prepare_layer(self, store, ref)
            if (full_texture(self, store, k) == 0) return
        end do
        self%presents = self%presents + 1
        call show_list(self)
        if (.not. self%offscreen) call win_flush(self%win)
        is_shown = .true.
    contains
        pure logical function is_news(drawn, now)
            type(gpu_layer_t), intent(in) :: drawn
            type(canvas_layer_t), intent(in) :: now
            is_news = now%in_use .and. now%kind == LAYER_IMAGE .and. now%serial == drawn%serial .and. &
                now%version /= drawn%version
        end function is_news
    end function gb_present_news

    logical function native_only(self, frame) result(only)
        !! Hands the frame to the system's controls (theme macos); true when
        !! they show all of it, so no pixels of FortUI's own are needed.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        integer :: used
        logical :: painted
        only = .false.
        if (theme%kind /= STYLE_NATIVE) return
        call frame_records(frame, self%native_records, used)
        ! The background alone is the first command of every display list.
        painted = self%paint%n > 1
        if (appkit_present(win_native_handle(self%win), self%native_records, &
            int(used, c_long), merge(1_c_int, 0_c_int, painted)) == 0) return
        only = .not. painted
    end function native_only

    integer function gui_frame_cursor(frame) result(kind)
        !! Pointer shape for `frame`: explicit ui_set_cursor, else derived from
        !! the active or hovered widget.
        type(ui_frame_t), intent(in) :: frame
        integer :: k
        if (frame%cursor >= 0) then
            kind = frame%cursor
            return
        end if
        kind = WIN_CURSOR_DEFAULT
        do k = frame%count, 1, -1
            if (frame%nodes(k)%disabled) cycle
            if (frame%nodes(k)%active) then
                kind = node_cursor(frame%nodes(k)%kind)
                return
            end if
        end do
        do k = frame%count, 1, -1
            if (frame%nodes(k)%disabled) cycle
            if (frame%nodes(k)%hovered) then
                kind = node_cursor(frame%nodes(k)%kind)
                return
            end if
        end do
    contains
        integer function node_cursor(node_kind) result(c)
            integer, intent(in) :: node_kind
            select case (node_kind)
            case (UI_TEXT_INPUT, UI_TEXT_AREA)
                c = WIN_CURSOR_TEXT
            case (UI_LINK)
                c = WIN_CURSOR_POINTER
            case default
                c = WIN_CURSOR_DEFAULT
            end select
        end function node_cursor
    end function gui_frame_cursor

    subroutine record(self, frame, store, k)
        !! One display-list command into the frame's batches.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(canvas_store_t), intent(in), target :: store
        integer, intent(in) :: k
        real :: c(4), d(4)
        associate (cm => self%paint%cmds(k))
            select case (cm%kind)
            case (PAINT_RECT)
                call unpack(cm%fill, c)
                call unpack(cm%stroke, d)
                call gfx_add_shape(self%list, self%clip, [cm%x, cm%y, cm%w, cm%h], c, d, &
                    [cm%radius, cm%border, 0.0, merge(1.0, 0.0, cm%pattern == PATTERN_CHECKER)])
            case (PAINT_LINE)
                call unpack(cm%fill, c)
                call gfx_add_shape(self%list, self%clip, [cm%x, cm%y, cm%w, cm%h], c, c, &
                    [0.0, cm%border, 1.0, 0.0])
            case (PAINT_TEXT)
                call add_text(self, self%paint%text_of(k), cm%x, cm%y, cm%h, cm%face, cm%size, &
                    cm%fill)
            case (PAINT_CLIP)
                if (self%clip_depth < size(self%clip_stack, 2)) then
                    self%clip_depth = self%clip_depth + 1
                    self%clip_stack(:, self%clip_depth) = self%clip
                end if
                self%clip = intersect(self%clip, [nint(cm%x), nint(cm%y), nint(cm%w), nint(cm%h)])
            case (PAINT_UNCLIP)
                if (self%clip_depth > 0) then
                    self%clip = self%clip_stack(:, self%clip_depth)
                    self%clip_depth = self%clip_depth - 1
                end if
            case (PAINT_CANVAS)
                call record_canvas(self, frame, store, cm%node, cm%x, cm%y, cm%w, cm%h, cm%fill)
            case (PAINT_ICON)
                call add_icon(self, self%paint%text_of(k), cm%x, cm%y, nint(cm%size), cm%face, cm%fill)
            end select
        end associate
    end subroutine record

    pure function intersect(a, b) result(r)
        integer, intent(in) :: a(4), b(4)
        integer :: r(4), x0, y0, x1, y1
        x0 = max(a(1), b(1))
        y0 = max(a(2), b(2))
        x1 = min(a(1) + a(3), b(1) + b(3))
        y1 = min(a(2) + a(4), b(2) + b(4))
        r = [x0, y0, max(0, x1 - x0), max(0, y1 - y0)]
    end function intersect

    pure subroutine unpack(c, out)
        !! ui_rgba to 0..1 floats.
        integer(int32), intent(in) :: c
        real, intent(out) :: out(4)
        integer :: k
        do k = 1, 4
            out(k) = real(iand(ishft(c, -8 * (k - 1)), 255_int32)) / 255.0
        end do
    end subroutine unpack

    subroutine add_icon(self, what, x, y, px, state, colour)
        !! Icon `what` ("theme" LF "name") centred in the square of `px` pixels
        !! at (x, y): colour icons as they are, icons of one colour in `colour`.
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: what
        real, intent(in) :: x, y
        integer, intent(in) :: px, state
        integer(int32), intent(in) :: colour
        integer :: e, lf
        real :: c(4), x0, y0, u0, v0, u1, v1
        lf = index(what, achar(10))
        if (lf == 0) return
        e = icon_index(self, what(:lf - 1), what(lf + 1:), px, state)
        if (e == 0) return
        call unpack(colour, c)
        associate (ic => self%icons(e))
            if (ic%page == 0) return
            x0 = real(nint(x + 0.5 * real(px - ic%w)))
            y0 = real(nint(y + 0.5 * real(px - ic%h)))
            u0 = real(ic%x) / ATLAS
            v0 = real(ic%y) / self%pages(ic%page)%height
            u1 = real(ic%x + ic%w) / ATLAS
            v1 = real(ic%y + ic%h) / self%pages(ic%page)%height
            call gfx_add_quad(self%list, self%clip, self%pages(ic%page)%texture, .false., &
                reshape([x0, y0, x0 + ic%w, y0, x0 + ic%w, y0 + ic%h, x0, y0 + ic%h], [2, 4]), &
                reshape([u0, v0, u1, v0, u1, v1, u0, v1], [2, 4]), &
                merge([1.0, 1.0, 1.0, 1.0], c, ic%colour))
        end associate
    end subroutine add_icon

    integer function icon_index(self, icons, name, px, state) result(e)
        !! The atlas entry of an icon, loaded and placed when first drawn; 0
        !! when the theme has none.
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: icons, name
        integer, intent(in) :: px, state
        type(icon_entry_t), allocatable :: grown(:)
        type(icon_art_t) :: art
        character(len=:), allocatable :: key
        character(len=24) :: tail
        integer :: page, x, y
        logical :: ok
        write (tail, '(a, i0, a, i0)') '/', px, '/', state
        key = icons // '/' // name // trim(tail)
        do e = self%nicons, 1, -1
            if (self%icons(e)%key == key) return
        end do
        e = 0
        call icon_theme_art(icons, name, px, art, ok)
        if (.not. ok) return
        if (state == 1 .and. .not. art%mask) call emboss(art)
        if (.not. allocated(self%icons)) allocate (self%icons(32))
        if (self%nicons == size(self%icons)) then
            allocate (grown(2 * size(self%icons)))
            grown(1:self%nicons) = self%icons(1:self%nicons)
            call move_alloc(grown, self%icons)
        end if
        e = self%nicons + 1
        self%nicons = e
        self%icons(e) = icon_entry_t(key=key, w=art%width, h=art%height, colour=.not. art%mask)
        call place(self, art%width, art%height, page, x, y)
        if (page == 0) return
        self%icons(e)%page = page
        self%icons(e)%x = x
        self%icons(e)%y = y
        call texture_update(self, self%pages(page)%texture, x, y, art%rgba)
    end function icon_index

    subroutine emboss(art)
        !! A disabled icon as Windows 95 drew it: its shape in the shadow grey
        !! over the same shape in white, one pixel down and right.
        type(icon_art_t), intent(inout) :: art
        integer(int8), allocatable :: out(:, :, :)
        logical, allocatable :: solid(:, :)
        integer :: w, h
        w = art%width
        h = art%height
        allocate (out(4, w, h), solid(w, h))
        ! The dark lines are the shape; the light areas between them stay empty.
        solid = iand(int(art%rgba(4, :, :)), 255) >= 128 .and. &
            iand(int(art%rgba(1, :, :)), 255) + 2 * iand(int(art%rgba(2, :, :)), 255) + &
            iand(int(art%rgba(3, :, :)), 255) < 400
        out = 0_int8
        where (solid(1:w - 1, 1:h - 1))
            out(1, 2:w, 2:h) = -1_int8
            out(2, 2:w, 2:h) = -1_int8
            out(3, 2:w, 2:h) = -1_int8
            out(4, 2:w, 2:h) = -1_int8
        end where
        where (solid)
            out(1, :, :) = int(z'80', int8)
            out(2, :, :) = int(z'80', int8)
            out(3, :, :) = int(z'80', int8)
            out(4, :, :) = -1_int8
        end where
        call move_alloc(out, art%rgba)
    end subroutine emboss

    integer function text_base(self, slot, y, line_h) result(base)
        !! The baseline of a line of text whose box starts at y. Fonts reserve
        !! more room above their capitals than below the baseline, which leaves
        !! labels low in their controls, so the capitals are centred. Pixel
        !! designs and cells keep the font's own metrics.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: slot
        real, intent(in) :: y, line_h
        base = nint(y + 0.5 * (line_h - real(slots(slot)%height))) + slots(slot)%ascent
        if (slots(slot)%mono .or. slots(slot)%face == FACE_CELL) return
        if (slots(slot)%drop <= 0.0) slots(slot)%drop = &
            0.5 * real(self%glyphs(glyph_index(self, slot, iachar("H")))%top)
        if (slots(slot)%drop > 0.0) base = nint(y + 0.5 * line_h + slots(slot)%drop)
    end function text_base

    subroutine add_text(self, str, x, y, line_h, face, size_px, colour)
        !! Glyph quads of `str` with its line box at (x, y), whole pixels, drawn
        !! 1:1 from the atlas; every glyph sits on the face's baseline.
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: str
        real, intent(in) :: x, y, line_h, size_px
        integer, intent(in) :: face
        integer(int32), intent(in) :: colour
        call add_line(self, str, x, y, line_h, font_slot(face, face_px(face, size_px)), colour)
    end subroutine add_text

    subroutine add_line(self, str, x, y, line_h, slot, colour)
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: str
        real, intent(in) :: x, y, line_h
        integer, intent(in) :: slot
        integer(int32), intent(in) :: colour
        integer :: pos, cp, g, pen, base, pen26, adv26, left, w, width, xstart
        if (slot == 0) return
        base = text_base(self, slot, y, line_h)
        call line_extent(slot, str, width, xstart)
        pen26 = 0
        pos = 1
        do while (pos <= len(str))
            cp = next_codepoint(str, pos)
            g = glyph_index(self, slot, cp)
            call layout_metrics(slot, cp, adv26, left, w)
            pen = nint(x) + xstart + floor26(pen26)
            call add_glyph(self, g, pen, base, colour)
            pen26 = pen26 + adv26
        end do
    end subroutine add_line

    subroutine add_glyph(self, g, pen, base, colour)
        !! Atlas entry g with its origin at (pen, base), whole pixels.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: g, pen, base
        integer(int32), intent(in) :: colour
        real :: c(4), x0, y0, x1, y1, u0, v0, u1, v1
        call unpack(colour, c)
        associate (e => self%glyphs(g))
            if (e%page == 0) return
            if (e%colour) c(1:3) = 1.0
            x0 = real(pen + e%left)
            y0 = real(base - e%top)
            x1 = x0 + real(e%w)
            y1 = y0 + real(e%h)
            u0 = real(e%x) / ATLAS
            v0 = real(e%y) / self%pages(e%page)%height
            u1 = real(e%x + e%w) / ATLAS
            v1 = real(e%y + e%h) / self%pages(e%page)%height
            call gfx_add_quad(self%list, self%clip, self%pages(e%page)%texture, .false., &
                reshape([x0, y0, x1, y0, x1, y1, x0, y1], [2, 4]), &
                reshape([u0, v0, u1, v0, u1, v1, u0, v1], [2, 4]), c)
        end associate
    end subroutine add_glyph

    ! --- canvas ------------------------------------------------------------------------------------------------

    subroutine sync_layers(self, store)
        !! GPU resources follow the store slots (released or reassigned slots).
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in) :: store
        type(gpu_layer_t), allocatable :: grown(:)
        integer :: k, n
        n = 0
        if (allocated(store%layers)) n = size(store%layers)
        if (size(self%layers) < n) then
            allocate (grown(n))
            grown(1:size(self%layers)) = self%layers
            call move_alloc(grown, self%layers)
        end if
        if (allocated(self%grids)) then
            do k = 1, size(self%grids)
                if (k <= n) then
                    if (store%layers(k)%in_use) cycle
                end if
                call drop_rows(self, self%grids(k))
            end do
        end if
        do k = 1, size(self%layers)
            if (self%layers(k)%serial == 0) cycle
            if (k > n) then
                call free_layer(self, k)
            else if (.not. store%layers(k)%in_use .or. &
                    store%layers(k)%serial /= self%layers(k)%serial) then
                call free_layer(self, k)
            end if
        end do
    end subroutine sync_layers

    integer function minified(self, store, ref, sw, sh) result(tex)
        !! The texture to draw image layer `ref` with, sw by sh pixels: the
        !! image itself, or where it shrinks more than twofold the level
        !! halved until it shrinks less.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        type(ui_layer_ref_t), intent(in) :: ref
        real, intent(in) :: sw, sh
        integer :: level, w, h
        level = 0
        w = self%layers(ref%slot)%width
        h = self%layers(ref%slot)%height
        do while (w > 2.0 * max(sw, 1.0) .and. h > 2.0 * max(sh, 1.0) .and. w > 1 .and. h > 1 &
                .and. level < MIP_LEVELS)
            level = level + 1
            w = w / 2
            h = h / 2
        end do
        tex = image_texture(self, store, ref%slot, level)
    end function minified

    integer function image_texture(self, store, slot, level) result(tex)
        !! The texture of image layer `slot` halved `level` times. A level not
        !! made yet is made on a thread, and the frame draws the nearest level
        !! there is (or the image) until a later frame takes it.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        integer, intent(in) :: slot, level
        integer :: d
        tex = 0
        if (self%layers(slot)%width <= 0 .or. self%layers(slot)%height <= 0) return
        if (level == 0) then
            tex = full_texture(self, store, slot)
            return
        end if
        call take_halving(self, slot, .false.)
        if (self%layers(slot)%mip(level) == 0 .and. .not. associated(self%layers(slot)%halving)) &
            call start_halving(self, store, slot, level)
        ! frames read back show the same pixels however fast the thread is
        if (self%offscreen) call take_halving(self, slot, .true.)
        associate (mip => self%layers(slot)%mip)
            tex = mip(level)
            if (tex /= 0) return
            do d = 1, MIP_LEVELS
                if (level - d >= 1) tex = mip(level - d)
                if (tex /= 0) return
                if (level + d <= MIP_LEVELS) tex = mip(level + d)
                if (tex /= 0) return
            end do
        end associate
        tex = full_texture(self, store, slot)
    end function image_texture

    integer function full_texture(self, store, slot) result(tex)
        !! The texture of image layer `slot` at its full size.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        integer, intent(in) :: slot
        integer(int32), pointer, contiguous :: pixels(:)
        logical :: is_new
        associate (g => self%layers(slot), l => store%layers(slot))
            is_new = g%texture == 0
            if (is_new) then
                g%texture = texture_create(self, g%width, g%height)
                g%is_old = .true.
            end if
            if (associated(l%lent) .and. .not. self%gpu) then
                call share_pixels(self, g, l, is_new)
            else if (g%is_old) then
                call image_pixels(l, pixels)
                call upload_pixels(self, g%texture, pixels, g%width, g%height)
            end if
            g%is_old = .false.
            tex = g%texture
        end associate
    end function full_texture

    subroutine share_pixels(self, g, l, is_new)
        !! The texture shows a lent image where it is, which may be another
        !! place than in the last frame.
        type(gui_backend_t), intent(inout) :: self
        type(gpu_layer_t), intent(inout) :: g
        type(canvas_layer_t), intent(in) :: l
        logical, intent(in) :: is_new
        integer :: k, n
        n = l%area_count - g%areas_shown
        if (is_new .or. n > LENT_AREAS) then
            call cpu_texture_share(self%cpu, g%texture, l%lent, &
                reshape([0, 0, g%width, g%height], [4, 1]), l%is_opaque)
        else
            call cpu_texture_share(self%cpu, g%texture, l%lent, &
                l%area(:, [(1 + mod(k, LENT_AREAS), k = g%areas_shown, l%area_count - 1)]), l%is_opaque)
        end if
        g%areas_shown = l%area_count
    end subroutine share_pixels

    subroutine start_halving(self, store, slot, level)
        !! Levels down to `level` made on a thread, from the smallest made so
        !! far or else from a copy of the image (the store may change it).
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        integer, intent(in) :: slot, level
        type(halving_t), pointer :: hv
        integer(int32), pointer, contiguous :: pixels(:)
        associate (g => self%layers(slot))
            allocate (hv)
            if (allocated(g%deep) .and. g%deep_level < level) then
                hv%first = g%deep_level
                hv%src%w = g%deep_w
                hv%src%h = g%deep_h
                call move_alloc(g%deep, hv%src%px)
                g%deep_level = 0
            else
                hv%src%w = g%width
                hv%src%h = g%height
                call image_pixels(store%layers(slot), pixels)
                hv%src%px = pixels(1:g%width * g%height)
            end if
            hv%last = level
            g%halving => hv
            call job_start(g%job, c_funloc(halving_work), c_loc(hv), self%waker())
        end associate
    end subroutine start_halving

    subroutine take_halving(self, slot, wait)
        !! The levels a finished halving made, uploaded (or waited for).
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: slot
        logical, intent(in) :: wait
        integer :: k
        associate (g => self%layers(slot))
            if (.not. associated(g%halving)) return
            if (.not. wait .and. .not. job_done(g%job)) return
            call job_wait(g%job)
            associate (hv => g%halving)
                do k = hv%first + 1, hv%last
                    if (.not. allocated(hv%out(k)%px)) cycle
                    if (g%mip(k) /= 0) cycle
                    g%mip(k) = texture_create(self, hv%out(k)%w, hv%out(k)%h)
                    call upload_pixels(self, g%mip(k), hv%out(k)%px, hv%out(k)%w, hv%out(k)%h)
                end do
                if (allocated(hv%out(hv%last)%px) .and. &
                    (.not. allocated(g%deep) .or. g%deep_level < hv%last)) then
                    call move_alloc(hv%out(hv%last)%px, g%deep)
                    g%deep_level = hv%last
                    g%deep_w = hv%out(hv%last)%w
                    g%deep_h = hv%out(hv%last)%h
                end if
            end associate
            deallocate (g%halving)
            nullify (g%halving)
        end associate
    end subroutine take_halving

    integer(c_int) function halving_work(data) bind(c)
        !! The thread of a halving: each level from the one above.
        type(c_ptr), value :: data
        type(halving_t), pointer :: hv
        integer :: k
        call c_f_pointer(data, hv)
        do k = hv%first + 1, hv%last
            if (k == hv%first + 1) then
                call halve(hv%src%px, hv%src%w, hv%src%h, hv%out(k)%px, hv%out(k)%w, hv%out(k)%h)
            else
                call halve(hv%out(k - 1)%px, hv%out(k - 1)%w, hv%out(k - 1)%h, hv%out(k)%px, &
                    hv%out(k)%w, hv%out(k)%h)
            end if
        end do
        halving_work = 0
    end function halving_work

    subroutine halve(src, w, h, dst, nw, nh)
        !! Packed pixels (w by h, row by row) halved by 2 x 2 averaging,
        !! weighted by alpha so that transparent pixels add no colour.
        integer(int32), intent(in) :: src(:)
        integer, intent(in) :: w, h
        integer(int32), allocatable, intent(out) :: dst(:)
        integer, intent(out) :: nw, nh
        integer :: x, y, i, j, sa, a1, a2, a3, a4, r, g, b
        integer(int32) :: p1, p2, p3, p4
        nw = max(1, w / 2)
        nh = max(1, h / 2)
        allocate (dst(nw * nh))
        do y = 1, nh
            i = 1 + (2 * y - 2) * w
            j = 1 + (y - 1) * nw
            do x = 1, nw
                p1 = src(i)
                p2 = src(i + 1)
                p3 = src(i + w)
                p4 = src(i + w + 1)
                a1 = ibits(p1, 24, 8)
                a2 = ibits(p2, 24, 8)
                a3 = ibits(p3, 24, 8)
                a4 = ibits(p4, 24, 8)
                sa = a1 + a2 + a3 + a4
                if (sa == 0) then
                    dst(j) = 0
                else
                    r = (a1 * ibits(p1, 0, 8) + a2 * ibits(p2, 0, 8) + a3 * ibits(p3, 0, 8) + &
                        a4 * ibits(p4, 0, 8) + sa / 2) / sa
                    g = (a1 * ibits(p1, 8, 8) + a2 * ibits(p2, 8, 8) + a3 * ibits(p3, 8, 8) + &
                        a4 * ibits(p4, 8, 8) + sa / 2) / sa
                    b = (a1 * ibits(p1, 16, 8) + a2 * ibits(p2, 16, 8) + a3 * ibits(p3, 16, 8) + &
                        a4 * ibits(p4, 16, 8) + sa / 2) / sa
                    dst(j) = ior(ior(r, ishft(g, 8)), ior(ishft(b, 16), ishft((sa + 2) / 4, 24)))
                end if
                i = i + 2
                j = j + 1
            end do
        end do
    end subroutine halve

    subroutine upload_pixels(self, id, pixels, w, h)
        !! Packed pixels (w by h) into texture id, without a copy.
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: id, w, h
        integer(int32), intent(in), target, contiguous :: pixels(:)
        integer(int8), pointer :: rgba(:, :, :)
        call c_f_pointer(c_loc(pixels), rgba, [4, w, h])
        call texture_update(self, id, 0, 0, rgba)
    end subroutine upload_pixels

    subroutine release_mips(self, k)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: k
        integer :: m
        if (associated(self%layers(k)%halving)) then
            call job_wait(self%layers(k)%job)
            deallocate (self%layers(k)%halving)
            nullify (self%layers(k)%halving)
        end if
        do m = 1, MIP_LEVELS
            if (self%layers(k)%mip(m) /= 0) call texture_release(self, self%layers(k)%mip(m))
        end do
        self%layers(k)%mip = 0
        if (allocated(self%layers(k)%deep)) deallocate (self%layers(k)%deep)
        self%layers(k)%deep_level = 0
    end subroutine release_mips

    subroutine free_layer(self, k)
        type(gui_backend_t), intent(inout) :: self
        integer, intent(in) :: k
        if (self%layers(k)%texture /= 0) call texture_release(self, self%layers(k)%texture)
        call release_mips(self, k)
        if (self%layers(k)%count > 0) call layer_release(self, k)
        self%layers(k) = gpu_layer_t()
    end subroutine free_layer

    subroutine record_canvas(self, frame, store, index, x, y, w, h, fill)
        !! A canvas: fill, its rectangles, paths, runs and layers in the
        !! order they came (images as textured quads, points and lines from
        !! their retained buffers), then its labels.
        type(gui_backend_t), intent(inout) :: self
        type(ui_frame_t), intent(in) :: frame
        type(canvas_store_t), intent(in), target :: store
        integer, intent(in) :: index
        real, intent(in) :: x, y, w, h
        integer(int32), intent(in) :: fill
        integer :: j, saved(4), r_done, p_done, u_done
        real :: c(4), z, ox, oy, sx, sy, sw, sh
        logical :: fresh, attributes, indices, upload, zooming
        saved = self%clip
        self%clip = intersect(self%clip, [nint(x), nint(y), nint(w), nint(h)])
        self%canvas_clip = self%clip
        if (fill /= 0) then
            call unpack(fill, c)
            call gfx_add_shape(self%list, self%clip, [x, y, w, h], c, c, [0.0, 0.0, 0.0, 0.0])
        end if
        associate (node => frame%nodes(index))
            z = node%canvas_view%zoom * self%scale
            ox = (node%x + node%canvas_view%pan_x) * self%scale
            oy = (node%y + node%canvas_view%pan_y) * self%scale
            ! rectangles, paths, runs and layers in the order they came
            zooming = run_zooming(self, z)
            r_done = node%rect_first - 1
            p_done = node%path_first - 1
            u_done = node%run_first - 1
            do j = node%layer_first, node%layer_first + node%layer_count - 1
                call record_until(self, frame, node, ox, oy, z, zooming, frame%layers(j)%seq, r_done, &
                    p_done, u_done)
                associate (ref => frame%layers(j))
                    if (ref%kind == LAYER_SPRITES) then
                        call record_sprites(self, store, store%layers(ref%slot), ox, oy, z)
                        cycle
                    end if
                    if (ref%vertex_slot > 0) upload = self%canvas%vertices(store, &
                        ref%vertex_slot, .false.)
                    fresh = self%layers(ref%slot)%serial /= ref%serial
                    call self%canvas%layer(ref, fresh, attributes, indices)
                    if (ref%kind == LAYER_CELLS) then
                        call record_cells(self, store%layers(ref%slot), ref%slot, ox, oy, z)
                        cycle
                    end if
                    if (ref%kind == LAYER_MESH) then
                        call record_mesh(self, store, ref, x, y, w, h)
                        cycle
                    end if
                    call prepare_layer(self, store, ref)
                    if (ref%kind == LAYER_IMAGE) then
                        associate (l => store%layers(ref%slot))
                            sx = ox + l%rect(1) * z
                            sy = oy + l%rect(2) * z
                            sw = l%rect(3) * z
                            sh = l%rect(4) * z
                        end associate
                        if (self%layers(ref%slot)%width > 0) call gfx_add_quad(self%list, &
                            self%clip, minified(self, store, ref, sw, sh), .true., reshape([sx, sy, &
                            sx + sw, sy, sx + sw, sy + sh, sx, sy + sh], [2, 4]), &
                            reshape([0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0], [2, 4]), &
                            [1.0, 1.0, 1.0, 1.0])
                    else if (self%layers(ref%slot)%count > 0) then
                        call gfx_add_layer(self%list, self%clip, ref%slot, &
                            self%layers(ref%slot)%count, real([real(self%pw), real(self%ph), &
                            0.0, 0.0, z, ox, oy, z, store%layers(ref%slot)%min_pixels * &
                            self%scale, self%scale, 0.0, 0.0], c_float))
                    end if
                end associate
            end do
            call record_until(self, frame, node, ox, oy, z, zooming, huge(1), r_done, p_done, u_done)
            do j = node%label_first, node%label_first + node%label_count - 1
                associate (lab => frame%labels(j))
                    call add_label(self, lab%text, ox + lab%x * z, oy + lab%y * z, lab%size, &
                        lab%rgba, fill)
                end associate
            end do
        end associate
        self%clip = saved
    end subroutine record_canvas

    subroutine record_sprites(self, store, l, ox, oy, z)
        !! Sprites as textured quads of their image's texture, which is
        !! uploaded only when the image changed; the quads cost four corners
        !! each and no drawing on the CPU.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        type(canvas_layer_t), intent(in) :: l
        real, intent(in) :: ox, oy, z
        integer :: k, tex
        real :: xy(2, 4), uv(2, 4)
        type(ui_layer_ref_t) :: image
        logical :: attributes, indices
        if (l%vertex_slot <= 0 .or. .not. allocated(l%xy) .or. .not. allocated(l%sizes)) return
        image = store%ref(l%vertex_slot)
        ! counted as the image's uploads, as for an image layer
        call self%canvas%layer(image, self%layers(image%slot)%serial /= image%serial, attributes, indices)
        call prepare_layer(self, store, image)
        tex = image_texture(self, store, l%vertex_slot, 0)
        if (tex == 0) return
        do k = 1, l%vertex_count
            xy(1, :) = ox + l%xy(1, 4 * k - 3:4 * k) * z
            xy(2, :) = oy + l%xy(2, 4 * k - 3:4 * k) * z
            uv = reshape(l%sizes(8 * k - 7:8 * k), [2, 4])
            call gfx_add_quad(self%list, self%clip, tex, .true., xy, uv, &
                [1.0, 1.0, 1.0, real(iand(ishft(l%rgba(k), -24), 255_int32)) / 255.0])
        end do
    end subroutine record_sprites

    subroutine record_mesh(self, store, ref, x, y, w, h)
        !! A mesh layer rasterized with depth into a texture of the canvas's
        !! pixel size, again only when its geometry, camera or size changed.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        type(ui_layer_ref_t), intent(in) :: ref
        real, intent(in) :: x, y, w, h
        integer :: pw, ph
        integer(int32), allocatable :: pixels(:)
        real, allocatable :: depth(:)
        type(canvas_camera_t) :: cam
        pw = max(1, nint(w))
        ph = max(1, nint(h))
        associate (g => self%layers(ref%slot), l => store%layers(ref%slot))
            if (g%serial /= ref%serial .or. g%version /= ref%version .or. &
                g%index_version /= ref%index_version .or. g%width /= pw .or. g%height /= ph) then
                if (g%serial /= ref%serial) call free_layer(self, ref%slot)
                if (g%texture /= 0 .and. (g%width /= pw .or. g%height /= ph)) then
                    call texture_release(self, g%texture)
                    g%texture = 0
                end if
                g%serial = ref%serial
                g%version = ref%version
                g%index_version = ref%index_version
                g%width = pw
                g%height = ph
                allocate (pixels(pw * ph), depth(pw * ph))
                pixels = 0
                depth = 1.0
                cam%m = reshape(l%camera, [4, 4])
                cam%light = l%light
                if (allocated(l%xyz) .and. allocated(l%indices)) call mesh_raster(l%xyz, l%rgba, &
                    reshape(l%indices(1:l%index_count), [3, l%index_count / 3]), cam, pw, ph, pixels, &
                    depth, l%normals)
                if (g%texture == 0) g%texture = texture_create(self, pw, ph)
                call upload_pixels(self, g%texture, pixels, pw, ph)
            end if
            if (g%texture /= 0) call gfx_add_quad(self%list, self%clip, g%texture, .true., &
                reshape([x, y, x + w, y, x + w, y + h, x, y + h], [2, 4]), &
                reshape([0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0], [2, 4]), [1.0, 1.0, 1.0, 1.0])
        end associate
    end subroutine record_mesh

    subroutine prepare_layer(self, store, ref)
        !! Rebuild the instances (or image) of a layer whose data changed.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        type(ui_layer_ref_t), intent(in) :: ref
        integer :: i, n, ia, ib, vs
        real :: c(4), d(4)
        associate (g => self%layers(ref%slot), l => store%layers(ref%slot))
            if (g%serial == ref%serial .and. g%version == ref%version .and. &
                g%index_version == ref%index_version .and. &
                g%vertex_version == ref%vertex_version .and. ref%kind /= LAYER_IMAGE) return
            if (ref%kind == LAYER_IMAGE .and. g%serial == ref%serial .and. &
                g%version == ref%version) return
            if (g%serial /= ref%serial) call free_layer(self, ref%slot)
            g%serial = ref%serial
            g%version = ref%version
            g%index_version = ref%index_version
            g%vertex_version = ref%vertex_version
            if (ref%kind == LAYER_IMAGE) then
                ! uploaded when first drawn, and then only at the sizes drawn
                ! into the same texture if it fits, where it differs from the last one
                if (g%texture /= 0 .and. (g%width /= l%image_width .or. g%height /= l%image_height)) then
                    call texture_release(self, g%texture)
                    g%texture = 0
                end if
                g%is_old = .true.
                call release_mips(self, ref%slot)
                g%width = l%image_width
                g%height = l%image_height
                return
            end if
            vs = ref%vertex_slot
            if (ref%kind == LAYER_POINTS) then
                n = min(ref%vertex_count, size(l%rgba), size(l%sizes))
                call ensure_data(g, n)
                do i = 1, n
                    call unpack(l%rgba(i), c)
                    g%data(:, i) = real([store%layers(vs)%xy(1, i), store%layers(vs)%xy(2, i), &
                        l%sizes(i), 0.0, c, c, 0.0, 0.0, 2.0, merge(1.0, 0.0, l%world_size)], &
                        c_float)
                end do
            else
                n = min(l%index_count, size(l%indices)) / 2
                call ensure_data(g, n)
                do i = 1, n
                    ia = int(l%indices(2 * i - 1)) + 1
                    ib = int(l%indices(2 * i)) + 1
                    call unpack(l%rgba(ia), c)
                    call unpack(l%rgba(ib), d)
                    g%data(:, i) = real([store%layers(vs)%xy(:, ia), store%layers(vs)%xy(:, ib), &
                        c, d, 0.0, l%line_width, 1.0, 1.0], c_float)
                end do
            end if
            g%count = n
            call layer_set(self, ref%slot, g%data, n)
        end associate
    end subroutine prepare_layer

    subroutine ensure_data(g, n)
        type(gpu_layer_t), intent(inout) :: g
        integer, intent(in) :: n
        if (allocated(g%data)) then
            if (size(g%data, 2) >= n) return
            deallocate (g%data)
        end if
        allocate (g%data(16, max(16, n + n / 4)))
    end subroutine ensure_data

    subroutine record_cells(self, l, number, ox, oy, z)
        !! A cell grid: background runs, then one glyph per cell (whole cells, so
        !! the grid stays exact whatever the font's advances), then underlines
        !! and strike-throughs.
        type(gui_backend_t), intent(inout) :: self
        type(canvas_layer_t), intent(in) :: l
        integer, intent(in) :: number ! of its slot
        real, intent(in) :: ox, oy, z
        real :: x0, y0, cw, ch, px, c(4), t, height
        integer :: r, col, k, first, slot, size26, top, thick, base
        integer :: opened(0:3), opened_in ! the fonts of the styles, looked for once
        logical :: is_new(0:max(0, l%rows - 1))
        if (l%cols <= 0 .or. l%rows <= 0 .or. .not. allocated(l%cp)) return
        x0 = ox + l%rect(1) * z
        y0 = oy + l%rect(2) * z
        cw = l%rect(3) * z / real(l%cols)
        ch = l%rect(4) * z / real(l%rows)
        size26 = cell_size26(l%cell_size * self%scale)
        call open_grid()
        do r = 0, l%rows - 1
            associate (row => self%grids(number)%rows(r + 1))
                is_new(r) = .not. is_kept(row, r * l%cols)
                if (is_new(r)) call keep_cells(row, r * l%cols)
                k = r * l%cols
                first = 0
                do col = merge(l%cols, 1, row%one_bg), l%cols
                    if (col < l%cols) then
                        if (l%bg(k + col + 1) == l%bg(k + first + 1)) cycle
                    end if
                    if (alpha(l%bg(k + first + 1)) > 0) then
                        call unpack(l%bg(k + first + 1), c)
                        call gfx_add_shape(self%list, self%clip, [x0 + real(first) * cw, &
                            y0 + real(r) * ch, real(col - first) * cw, ch], c, c, [0.0, 0.0, 0.0, 0.0])
                    end if
                    first = col
                end do
            end associate
        end do
        if (l%extend_edges) call edges()
        opened = -1
        opened_in = slot_epoch
        do r = 0, l%rows - 1
            associate (piece => self%grids(number)%rows(r + 1)%piece)
                if (is_new(r)) then
                    call gfx_piece_clear(self%list, piece)
                    call add_letters(piece)
                end if
                call gfx_add_piece(self%list, self%clip, piece)
            end associate
        end do
        ! The underline keeps its thickness of room below the baseline, the
        ! strike-through is a quarter of the height above it.
        slot = cell_slot(size26, .false., .false.)
        base = nint(0.8 * ch)
        height = ch
        if (slot > 0) then
            base = slots(slot)%ascent
            height = real(slots(slot)%height)
        end if
        thick = max(1, min((nint(height) - base) / 2, nint(height) / 14))
        t = max(1.0, real(nint(self%scale)))
        do r = 0, l%rows - 1
            if (.not. self%grids(number)%rows(r + 1)%has_lines) cycle
            do col = 0, l%cols - 1
                k = r * l%cols + col + 1
                if (iand(l%attr(k), CELL_BAR) /= 0) then
                    call unpack(l%fg(k), c)
                    call gfx_add_shape(self%list, self%clip, [x0 + real(col) * cw, &
                        y0 + real(r) * ch, 2.0 * t, ch], c, c, [0.0, 0.0, 0.0, 0.0])
                end if
                if (iand(l%attr(k), CELL_UNDERLINE + CELL_STRIKE) == 0) cycle
                call unpack(l%fg(k), c)
                px = cw
                if (iand(l%attr(k), CELL_WIDE) /= 0) px = 2.0 * cw
                top = nint(y0 + real(r) * ch + 0.5 * (ch - height)) + base
                if (iand(l%attr(k), CELL_UNDERLINE) /= 0) call gfx_add_shape(self%list, self%clip, &
                    [x0 + real(col) * cw, real(top + min(thick, nint(height) - thick - base)), px, &
                    real(thick)], c, c, [0.0, 0.0, 0.0, 0.0])
                if (iand(l%attr(k), CELL_STRIKE) /= 0) call gfx_add_shape(self%list, self%clip, &
                    [x0 + real(col) * cw, real(top - nint(height) / 4), px, real(thick)], c, c, &
                    [0.0, 0.0, 0.0, 0.0])
            end do
        end do
    contains
        subroutine open_grid()
            !! The kept rows of this grid, empty ones when it is another one or
            !! at another place.
            type(cell_grid_t), allocatable :: more(:)
            integer :: j, n
            n = 0
            if (allocated(self%grids)) n = size(self%grids)
            if (number > n) then
                allocate (more(max(number, 2 * n)))
                do j = 1, n
                    more(j) = self%grids(j)
                end do
                call move_alloc(more, self%grids)
            end if
            associate (grid => self%grids(number))
                if (allocated(grid%rows)) then
                    if (size(grid%rows) == l%rows .and. all(grid%place == [x0, y0, cw, ch]) .and. &
                        grid%size26 == size26 .and. grid%epoch == slot_epoch) return
                end if
                call drop_rows(self, grid)
                allocate (grid%rows(l%rows))
                do j = 1, l%rows
                    grid%rows(j)%piece = gfx_piece_new(self%list)
                end do
                grid%place = [x0, y0, cw, ch]
                grid%size26 = size26
                grid%epoch = slot_epoch
            end associate
        end subroutine open_grid

        pure logical function is_kept(row, before)
            !! The row shows what the cells behind number `before` do.
            type(cell_row_t), intent(in) :: row
            integer, intent(in) :: before
            integer(int32) :: differ
            integer :: j, n
            is_kept = .false.
            if (.not. allocated(row%cp)) return
            n = l%cols
            if (size(row%cp) /= n) return
            differ = 0
            do j = 1, n
                differ = ior(differ, ior(ieor(row%cp(j), l%cp(before + j)), ieor(row%attr(j), l%attr(before + j))))
                differ = ior(differ, ior(ieor(row%fg(j), l%fg(before + j)), ieor(row%bg(j), l%bg(before + j))))
            end do
            is_kept = differ == 0
        end function is_kept

        subroutine keep_cells(row, before)
            type(cell_row_t), intent(inout) :: row
            integer, intent(in) :: before
            associate (a => before + 1, b => before + l%cols)
                row%cp = l%cp(a:b)
                row%fg = l%fg(a:b)
                row%bg = l%bg(a:b)
                row%attr = l%attr(a:b)
            end associate
            row%one_bg = all(row%bg == row%bg(1))
            row%has_lines = any(iand(row%attr, CELL_BAR + CELL_UNDERLINE + CELL_STRIKE) /= 0)
        end subroutine keep_cells

        subroutine add_letters(piece)
            !! One glyph for each cell of row r.
            integer, intent(in) :: piece
            integer :: col, k, cp, x, top, cells, style, slot
            logical :: bold, italic
            do col = 0, l%cols - 1
                k = r * l%cols + col + 1
                cp = l%cp(k)
                if (cp <= 32 .or. iand(l%attr(k), CELL_CONT) /= 0) cycle
                x = nint(x0 + real(col) * cw)
                if (is_box(cp)) then ! from edge to edge, the same in every style
                    top = nint(y0 + real(r) * ch)
                    call add_cell(piece, box_index(self, cp, max(1, nint(x0 + real(col + 1) * cw) - x), &
                        max(1, nint(y0 + real(r + 1) * ch) - top)), x, top, l%fg(k))
                    cycle
                end if
                bold = iand(l%attr(k), CELL_BOLD) /= 0
                italic = iand(l%attr(k), CELL_ITALIC) /= 0
                style = merge(1, 0, bold) + merge(2, 0, italic)
                if (opened(style) < 0) then
                    slot = cell_slot(size26, bold, italic)
                    if (slot_epoch /= opened_in) opened = -1 ! this one took the places of the others
                    opened_in = slot_epoch
                    opened(style) = slot
                end if
                slot = opened(style)
                if (slot == 0) cycle
                cells = 1
                if (iand(l%attr(k), CELL_WIDE) /= 0) then
                    cells = 2
                else if (col + 1 < l%cols) then
                    ! A symbol between spaces may reach into the one behind it.
                    if (l%cp(k + 1) <= 32 .and. l%bg(k + 1) == l%bg(k)) cells = 2
                    if (col > 0) then
                        if (l%cp(k - 1) > 32) cells = 1
                    end if
                end if
                call add_cell(piece, cell_glyph(self, slot, cp, cells, nint(cw), nint(ch)), x, &
                    text_base(self, slot, y0 + real(r) * ch, ch), l%fg(k))
            end do
        end subroutine add_letters

        subroutine add_cell(piece, g, pen, base, colour)
            !! As add_glyph, into a piece.
            integer, intent(in) :: piece, g, pen, base
            integer(int32), intent(in) :: colour
            real :: c(4), box(4), uv(4)
            call unpack(colour, c)
            associate (e => self%glyphs(g))
                if (e%page == 0) return
                if (e%colour) c(1:3) = 1.0
                box = real([pen + e%left, base - e%top, pen + e%left + e%w, base - e%top + e%h])
                uv = real([e%x, e%y, e%x + e%w, e%y + e%h])
                uv(1:3:2) = uv(1:3:2) / ATLAS
                uv(2:4:2) = uv(2:4:2) / self%pages(e%page)%height
                call gfx_piece_picture(self%list, piece, self%pages(e%page)%texture, box, uv, c)
            end associate
        end subroutine add_cell

        subroutine edges()
            !! The last column's backgrounds out to the right edge of the clip, so
            !! a full-width bar (tmux's status line) reaches the window edge. The
            !! strip below the last row is no row and keeps the canvas fill, the
            !! terminal's default background.
            real :: xr, right
            integer :: j
            xr = x0 + real(l%cols) * cw
            right = real(self%clip(1) + self%clip(3))
            if (right <= xr) return
            do j = 0, l%rows - 1
                k = j * l%cols + l%cols
                if (alpha(l%bg(k)) == 0 .or. iand(l%attr(k), CELL_CURSOR) /= 0) cycle
                call unpack(l%bg(k), c)
                call gfx_add_shape(self%list, self%clip, [xr, y0 + real(j) * ch, right - xr, &
                    ch], c, c, [0.0, 0.0, 0.0, 0.0])
            end do
        end subroutine edges
        pure integer function alpha(rgba)
            integer(int32), intent(in) :: rgba
            alpha = iand(ishft(rgba, -24), 255_int32)
        end function alpha
    end subroutine record_cells

    subroutine add_label(self, str, cx, y, size, rgba, fill)
        !! Canvas label centred below its anchor; without a colour of its own it
        !! contrasts with the canvas fill.
        type(gui_backend_t), intent(inout) :: self
        character(*), intent(in) :: str
        real, intent(in) :: cx, y, size
        integer(int32), intent(in) :: rgba, fill
        integer :: slot, face, width, xstart
        real :: px
        face = FACE_REGULAR
        px = size * self%scale
        slot = font_slot(face, face_px(face, px))
        if (slot == 0) return
        call line_extent(slot, str, width, xstart)
        call add_text(self, str, real(nint(cx - 0.5 * real(width))), y + 2.0 * self%scale, &
            real(slots(slot)%height), face, px, merge(rgba, contrast(fill), rgba /= -1))
    end subroutine add_label

    integer(int32) function contrast(fill) result(c)
        !! Near-black on light fills, near-white on dark ones (the theme's text
        !! colour where the canvas has no fill).
        integer(int32), intent(in) :: fill
        real :: f(4), lum
        if (fill == 0) then
            c = theme%on_surface
            return
        end if
        call unpack(fill, f)
        lum = 0.2126 * f(1) + 0.7152 * f(2) + 0.0722 * f(3)
        c = merge(int(z'FF202020', int32), int(z'FFF0F0F0', int32), lum > 0.5)
    end function contrast

    ! --- tests ------------------------------------------------------------------------------------------------

    subroutine gui_read_pixels(backend, rgba, width, height)
        !! The last frame of an offscreen backend as RGBA bytes (tests).
        class(ui_backend_t), intent(inout) :: backend
        integer(int8), allocatable, intent(out) :: rgba(:, :, :)
        integer, intent(out) :: width, height
        width = 0
        height = 0
        select type (self => backend)
        type is (gui_backend_t)
            if (.not. self%offscreen .or. .not. self%active) return
            if (self%gpu) then
                call gpu_read(self%dev, rgba)
            else
                rgba = self%card%rgba
            end if
            width = self%pw
            height = self%ph
        end select
    end subroutine gui_read_pixels

    subroutine gui_inject(backend, ev)
        !! A window event as if the window had sent it (tests, scripted input).
        class(ui_backend_t), intent(inout) :: backend
        type(win_event_t), intent(in) :: ev
        select type (self => backend)
        type is (gui_backend_t)
            if (self%active) call enqueue(self, ev)
        end select
    end subroutine gui_inject

    subroutine gb_network(self, transport)
        !! Plain HTTP over sockets that never block the frame.
        class(gui_backend_t), intent(inout) :: self
        class(net_transport_t), allocatable, intent(out) :: transport
        allocate (transport, source=system_transport(self%waker()))
    end subroutine gb_network

end module fortui_gui
