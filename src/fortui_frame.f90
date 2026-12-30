module fortui_frame
    !! Backend-neutral semantic frame produced by the FortUI composition DSL.
    use iso_fortran_env, only: int32, int64
    use fortui_layout, only: layout_box_t
    use fortui_theme, only: theme, FACE_STRONG, FACE_MONO, ROLE_LABEL, ROLE_COUNT
    use fortui_text, only: text_line_t, text_cell, TEXT_DEFAULT_SIZE, TEXT_STYLE_REGULAR, &
        TEXT_STYLE_BOLD, TEXT_STYLE_MONO, text_hash, text_masked
    implicit none
    private

    integer, parameter, public :: UI_NONE = 0
    integer, parameter, public :: UI_TEXT = 1
    integer, parameter, public :: UI_BUTTON = 2
    integer, parameter, public :: UI_SLIDER = 3
    integer, parameter, public :: UI_CHECKBOX = 4
    integer, parameter, public :: UI_TAB = 5
    integer, parameter, public :: UI_CANVAS = 6
    integer, parameter, public :: UI_SCROLL_TEXT = 7
    integer, parameter, public :: UI_TEXT_INPUT = 8
    ! A hyperlink: activated like a button, and a location the host can open itself.
    integer, parameter, public :: UI_LINK = 9
    ! A text field of several lines: Enter starts a new line instead of submitting.
    integer, parameter, public :: UI_TEXT_AREA = 10
    integer, parameter, public :: UI_LIST_BOX = 11
    ! A short label in a rounded shape: chips (filters, tags) and badges (counts).
    integer, parameter, public :: UI_CHIP = 12
    ! A symbol drawn from strokes in a 24 x 24 box (fortui_icons).
    integer, parameter, public :: UI_ICON = 13
    ! A choice of one option shown closed: the platform's own picker where
    ! there is one (browsers, phones), a drop-down list elsewhere.
    integer, parameter, public :: UI_SELECT = 14
    ! An item of a menu, or with look "fui-menubar" a menu's title in its bar:
    ! text the label, body the shortcut, caret the byte of the access key.
    integer, parameter, public :: UI_MENU_ITEM = 15
    ! A line between groups of menu items.
    integer, parameter, public :: UI_SEPARATOR = 16
    ! A titled frame around a group of controls (group_begin): text the title,
    ! focused while the keyboard focus is inside.
    integer, parameter, public :: UI_GROUP = 17
    ! How far something is (progress_bar): the value from 0 to 1, name says of what.
    integer, parameter, public :: UI_PROGRESS = 18

    integer, parameter, public :: LAYER_POINTS = 1
    integer, parameter, public :: LAYER_LINES = 2
    integer, parameter, public :: LAYER_VERTICES = 3
    integer, parameter, public :: LAYER_IMAGE = 4
    ! A grid of character cells (terminal screens, text-mode views).
    integer, parameter, public :: LAYER_CELLS = 5
    ! Triangles in 3D with depth, seen through a camera (fortui_mesh).
    integer, parameter, public :: LAYER_MESH = 6
    ! Textured quads cut from an image layer (canvas_sprites).
    integer, parameter, public :: LAYER_SPRITES = 7
    ! Cell attributes (canvas_cells): CELL_WIDE marks the first cell of a glyph
    ! two cells wide, CELL_CONT its second cell, which draws nothing.
    integer, parameter, public :: CELL_BOLD = 1, CELL_ITALIC = 2, CELL_UNDERLINE = 4, &
        CELL_STRIKE = 8, CELL_WIDE = 16, CELL_CONT = 32, CELL_DIM = 64
    ! The text cursor is on this cell (its colours already show it; edges do not
    ! spread it), and CELL_BAR draws it as a bar at the cell's left edge.
    integer, parameter, public :: CELL_CURSOR = 128, CELL_BAR = 256

    ! Presentation style tokens (role, default size and weight; backends choose colour).
    integer, parameter, public :: UI_BODY = 1
    integer, parameter, public :: UI_CAPTION = 2
    integer, parameter, public :: UI_HEADING = 3
    integer, parameter, public :: UI_TITLE = 4
    ! Monospaced text for code, logs and diffs; spaces are kept.
    integer, parameter, public :: UI_CODE = 5

    ! Semantic tones of text (backends choose the colours).
    integer, parameter, public :: UI_TONE_NORMAL = 0
    integer, parameter, public :: UI_TONE_POSITIVE = 1
    integer, parameter, public :: UI_TONE_NEGATIVE = 2
    integer, parameter, public :: UI_TONE_MUTED = 3
    integer, parameter, public :: UI_TONE_ACCENT = 4
    ! Roles of code tokens and diff lines (backends choose the colours).
    integer, parameter, public :: UI_TONE_KEYWORD = 5, UI_TONE_STRING = 6, UI_TONE_COMMENT = 7, &
        UI_TONE_NUMBER = 8, UI_TONE_TYPE = 9, UI_TONE_PREPROC = 10, UI_TONE_ADDED = 11, &
        UI_TONE_REMOVED = 12, UI_TONE_HUNK = 13, UI_TONE_LINK = 14, UI_TONE_STRONG = 15, &
        UI_TONE_EMPHASIS = 16
    ! A person's turn: something waits for a decision (amber).
    integer, parameter, public :: UI_TONE_ATTENTION = 17

    integer, parameter, public :: WIDTH_NATURAL = 0, WIDTH_FIXED = 1, WIDTH_FILL = 2

    ! How strongly a button asks to be pressed: the usual action, the primary
    ! (default) action of a view, or a quiet one (Fluent: secondary, primary and
    ! subtle buttons; Classic: push button, default push button, push button).
    integer, parameter, public :: UI_EMPHASIS_NORMAL = 0, UI_EMPHASIS_PRIMARY = 1, &
        UI_EMPHASIS_QUIET = 2

    ! Width that fills the remaining space of the current container.
    real, parameter, public :: UI_FILL = -1.0

    ! Pointer shapes: default arrow, text I-beam, pointing hand, crosshair,
    ! move, horizontal/vertical resize.
    integer, parameter, public :: UI_CURSOR_DEFAULT = 0, UI_CURSOR_TEXT = 1, &
        UI_CURSOR_POINTER = 2, UI_CURSOR_CROSSHAIR = 3, UI_CURSOR_MOVE = 4, &
        UI_CURSOR_RESIZE_EW = 5, UI_CURSOR_RESIZE_NS = 6


    type, public :: canvas_view_t
        !! Canvas transform: local = world * zoom + pan (logical units from canvas origin).
        real :: zoom = 1.0
        real :: pan_x = 0.0
        real :: pan_y = 0.0
    end type canvas_view_t

    type, public :: ui_layer_ref_t
        !! Descriptor of a retained drawable canvas layer referenced by one frame.
        !! `version`/`index_version` change whenever the store copied new data, so a
        !! backend compares them with what it realized; `vertex_*` names the shared
        !! vertex layer holding the positions.
        character(len=128) :: key = ""
        integer :: kind = 0
        integer :: slot = 0
        integer :: serial = 0
        integer :: version = 0
        integer :: index_version = 0
        integer :: vertex_slot = 0
        integer :: vertex_serial = 0
        integer :: vertex_version = 0
        integer :: vertex_count = 0
        ! its place in the order the canvas's parts came (seq of ui_frame_t)
        integer :: seq = 0
        integer :: index_count = 0
    end type ui_layer_ref_t

    type, public :: ui_label_t
        !! Canvas text label anchored at world coordinates, drawn at a fixed logical size.
        real :: x = 0.0
        real :: y = 0.0
        real :: size = 14.0
        integer(int32) :: rgba = -1
        character(len=:), allocatable :: text
    end type ui_label_t

    type, public :: ui_run_t
        !! Text placed by the application on a canvas: the baseline starts at
        !! world point (x, y), `size` is in world units, so the run scales with
        !! the canvas zoom. `anchor` is the application's reference for hit
        !! tests and edits.
        real :: x = 0.0, y = 0.0, size = 12.0
        integer(int32) :: rgba = int(z'FF000000', int32)
        character(len=64) :: family = ""
        logical :: bold = .false., italic = .false., underline = .false., strike = .false.
        logical :: kern = .false.        ! with the font's pair kerning
        real :: scale = 1.0              ! width of the characters, 1 as designed
        integer :: seq = 0               ! its place in the order the parts came
        ! a glyph of the font by its index, drawn instead of the text's
        ! characters (math fonts' size variants and parts have no code point)
        integer :: glyph = 0
        ! turned clockwise about its start by this many degrees, as in
        ! vertical text (90, 270) and turned text boxes
        integer :: turn = 0
        integer(int64) :: anchor = 0
        character(len=:), allocatable :: text
    end type ui_run_t

    type, public :: ui_rect_t
        !! A filled rectangle in world coordinates on a canvas.
        real :: x = 0.0, y = 0.0, w = 0.0, h = 0.0
        integer(int32) :: rgba = int(z'FF000000', int32)
        integer :: seq = 0                 ! its place in the order the parts came
        ! not drawn but clipping: 1 limits what follows to the rectangle, 2
        ! lifts that limit
        integer :: clip = 0
    end type ui_rect_t

    type, public :: ui_path_t
        !! A polygon or polyline in world coordinates on a canvas: its points
        !! (path_xy of the frame, first and count), filled (even-odd) and
        !! stroked; an alpha of 0 leaves either out.
        integer :: first = 0, count = 0
        logical :: closed = .true.
        integer(int32) :: fill = 0, stroke = 0
        real :: width = 1.0
        integer :: seq = 0                 ! its place in the order the parts came
    end type ui_path_t

    type, public :: ui_node_t
        integer :: kind = UI_NONE
        character(len=96) :: id = ""
        ! Variable length: labels, code lines and paragraphs are never cut.
        character(len=:), allocatable :: text
        real :: x = 0.0
        real :: y = 0.0
        real :: width = 0.0
        real :: height = 0.0
        logical :: focusable = .false.
        ! Takes every key while focused, Tab included (a terminal).
        logical :: keyboard = .false.
        ! A text whose runs of link tone the host makes links (text with `picked`).
        logical :: pickable = .false.
        ! A keyboard canvas that leaves chords with Ctrl or Meta to the
        ! application's shortcuts, as a text editor does (a document's pages).
        logical :: shortcuts = .false.
        logical :: disabled = .false.
        logical :: hovered = .false.
        logical :: focused = .false.
        logical :: active = .false.
        ! Asked into view in this frame (ui_reveal).
        logical :: reveal = .false.
        real :: value = 0.0
        real :: min_value = 0.0
        real :: max_value = 1.0
        logical :: checked = .false.
        ! A button with a pressed state (button pressed=); checked holds it.
        logical :: toggle = .false.
        integer :: style = UI_BODY
        integer :: tone = UI_TONE_NORMAL
        integer :: emphasis = UI_EMPHASIS_NORMAL
        ! A name the page styles by (data-look), and the address of the node in
        ! the page (the HTML id); both empty by default.
        character(len=32) :: look = ""
        character(len=64) :: anchor = ""
        ! Container the node was composed in (index into boxes; 0: page root).
        integer :: box = 0
        ! How the width was asked for: WIDTH_NATURAL, WIDTH_FIXED or WIDTH_FILL.
        integer :: width_mode = 0
        ! Runs of rich text: byte offset where each run ends, and its tone.
        integer, allocatable :: run_end(:), run_tone(:)
        real :: text_size = TEXT_DEFAULT_SIZE
        logical :: ellipsis = .false.
        character(len=:), allocatable :: file_accept
        ! Name of a control shown as a symbol: its tooltip and accessible name.
        character(len=:), allocatable :: tooltip
        ! Name of a control for assistive technology, where its text is no label.
        character(len=:), allocatable :: name
        ! A field whose text nobody sees (a key, a password): hosts show ui_node_shown.
        logical :: secret = .false.
        character(len=:), allocatable :: body
        type(text_line_t), allocatable :: lines(:)
        integer :: line_count = 0
        real :: scroll = 0.0, scroll_x = 0.0
        real :: content_height = 0.0
        integer :: caret = 0
        ! Where a text field's selection begins, equal to the caret without one.
        integer :: mark = 0
        logical :: markdown = .false.
        integer(int32) :: fill = 0
        type(canvas_view_t) :: canvas_view = canvas_view_t()
        integer :: layer_first = 0
        integer :: layer_count = 0
        integer :: label_first = 0
        integer :: label_count = 0
        integer :: run_first = 0, run_count = 0, rect_first = 0, rect_count = 0
        integer :: path_first = 0, path_count = 0
        ! What of the node may show (x, y, w, h; w < 0: all), e.g. inside a
        ! scroll container, and its layer (LAYER_* of fortui_layout).
        real :: clip(4) = [0.0, 0.0, -1.0, -1.0]
        integer :: layer = 0
        ! Strokes of a symbol (fortui_icons path text) on icons and buttons,
        ! and the character terminals show for it.
        character(len=:), allocatable :: icon, glyph
    end type ui_node_t

    type, public :: ui_frame_t
        type(ui_node_t), allocatable :: nodes(:)
        integer :: count = 0
        ! Containers of the composition, for hosts that lay out themselves.
        type(layout_box_t), allocatable :: boxes(:)
        integer :: box_count = 0
        type(ui_layer_ref_t), allocatable :: layers(:)
        integer :: layer_count = 0
        type(ui_label_t), allocatable :: labels(:)
        integer :: label_count = 0
        type(ui_run_t), allocatable :: runs(:)
        integer :: run_count = 0
        type(ui_rect_t), allocatable :: rects(:)
        integer :: rect_count = 0
        type(ui_path_t), allocatable :: paths(:)
        integer :: path_count = 0, point_count = 0
        ! the parts of canvases (rectangles, paths, runs, layers) counted in
        ! the order they came, so they are drawn in it
        integer :: seq = 0
        real, allocatable :: path_xy(:, :)
        ! Open-addressing index of node ids (0 = empty bucket).
        integer, allocatable :: buckets(:)
        ! Shortcuts the application named this frame (ui_shortcut label=), for
        ! hosts that show them: the terminal's function key line, tooltips.
        character(len=32) :: hint_keys(24) = ""
        character(len=40) :: hint_labels(24) = ""
        integer :: hint_count = 0
        ! The node whose tooltip shows, for hosts that draw it themselves (0: none).
        integer :: tip = 0
        ! Explicit pointer shape requested this frame (UI_CURSOR_*; -1: automatic).
        integer :: cursor = -1
        ! The menu bar for a system menu bar (menu_bar_begin on hosts with
        ! native_menus), in the description of fortwin's win_set_menu.
        character(len=:), allocatable :: menu_spec
    contains
        procedure :: reset => frame_reset
        procedure :: append => frame_append
        procedure :: find => frame_find
        procedure :: append_layer => frame_append_layer
        procedure :: append_label => frame_append_label
        procedure :: append_run => frame_append_run
        procedure :: append_rect => frame_append_rect
        procedure :: append_path => frame_append_path
    end type ui_frame_t

    public :: style_size, style_weight, label_size
    public :: ui_scroll_padding, ui_scrollbar_width, ui_input_padding, ui_control_padding
    public :: ui_control_height, ui_control_min_width, ui_check_size, ui_check_gap
    public :: ui_tab_height, ui_node_shown

contains

    ! Presentation metrics of the current theme, shared by composition (sizes and
    ! hit regions) and renderers.

    real function ui_scroll_padding()
        !! Space around scrolling content; none on a grid of character cells,
        !! where a fraction of a cell would be drawn as a whole one.
        real :: cw, ch
        ui_scroll_padding = theme%scroll_padding
        call text_cell(cw, ch)
        if (cw > 0.0) ui_scroll_padding = 0.0
    end function ui_scroll_padding

    real function ui_scrollbar_width()
        ui_scrollbar_width = theme%scrollbar_width
    end function ui_scrollbar_width

    real function ui_input_padding()
        ui_input_padding = theme%input_padding
    end function ui_input_padding

    real function ui_control_padding()
        ui_control_padding = theme%control_padding
    end function ui_control_padding

    real function ui_control_height()
        ui_control_height = theme%control_height
    end function ui_control_height

    real function ui_control_min_width()
        ui_control_min_width = theme%control_min_width
    end function ui_control_min_width

    real function ui_check_size()
        ui_check_size = theme%check_size
    end function ui_check_size

    real function ui_check_gap()
        ui_check_gap = theme%check_gap
    end function ui_check_gap

    real function ui_tab_height()
        ui_tab_height = theme%tab_height
    end function ui_tab_height

    function ui_node_shown(node) result(shown)
        !! A field as it is drawn: of a secret one the bullets, with the caret
        !! and the selection at their places among them.
        type(ui_node_t), intent(in) :: node
        type(ui_node_t) :: shown
        shown = node
        if (.not. node%secret .or. .not. allocated(node%body)) return
        shown%body = text_masked(node%body)
        shown%caret = len(text_masked(node%body(1:node%caret)))
        shown%mark = len(text_masked(node%body(1:node%mark)))
    end function ui_node_shown

    real function style_size(style) result(size)
        !! Logical text size of a style token in the current theme.
        integer, intent(in) :: style
        size = TEXT_DEFAULT_SIZE
        if (style >= 1 .and. style <= ROLE_COUNT) size = theme%text_size(style)
    end function style_size

    real function label_size() result(size)
        !! Text size of control labels (buttons, tabs, fields) in the current theme.
        size = theme%text_size(ROLE_LABEL)
    end function label_size

    integer function style_weight(style) result(weight)
        !! Font (TEXT_STYLE_REGULAR, TEXT_STYLE_BOLD or TEXT_STYLE_MONO) of a style token.
        integer, intent(in) :: style
        integer :: face
        weight = TEXT_STYLE_REGULAR
        if (style < 1 .or. style > ROLE_COUNT) return
        face = theme%text_face(style)
        if (face == FACE_STRONG) weight = TEXT_STYLE_BOLD
        if (face == FACE_MONO) weight = TEXT_STYLE_MONO
    end function style_weight

    subroutine frame_reset(self)
        class(ui_frame_t), intent(inout) :: self

        if (.not. allocated(self%nodes)) allocate(self%nodes(64))
        if (.not. allocated(self%buckets)) allocate(self%buckets(256))
        self%count = 0
        self%box_count = 0
        self%layer_count = 0
        self%label_count = 0
        self%run_count = 0
        self%rect_count = 0
        self%path_count = 0
        self%point_count = 0
        self%seq = 0
        self%hint_count = 0
        self%cursor = -1
        self%tip = 0
        self%menu_spec = ""
        self%buckets = 0
    end subroutine frame_reset

    integer function frame_append_layer(self, layer) result(index)
        class(ui_frame_t), intent(inout) :: self
        type(ui_layer_ref_t), intent(in) :: layer
        type(ui_layer_ref_t), allocatable :: grown(:)

        if (.not. allocated(self%layers)) allocate(self%layers(8))
        if (self%layer_count >= size(self%layers)) then
            allocate(grown(2 * size(self%layers)))
            grown(1:self%layer_count) = self%layers(1:self%layer_count)
            call move_alloc(grown, self%layers)
        end if
        self%layer_count = self%layer_count + 1
        self%layers(self%layer_count) = layer
        self%seq = self%seq + 1
        self%layers(self%layer_count)%seq = self%seq
        index = self%layer_count
    end function frame_append_layer

    subroutine frame_append_run(self, run)
        class(ui_frame_t), intent(inout) :: self
        type(ui_run_t), intent(in) :: run
        type(ui_run_t), allocatable :: grown(:)
        if (.not. allocated(self%runs)) allocate(self%runs(256))
        if (self%run_count >= size(self%runs)) then
            allocate(grown(2 * size(self%runs)))
            grown(1:self%run_count) = self%runs(1:self%run_count)
            call move_alloc(grown, self%runs)
        end if
        self%run_count = self%run_count + 1
        self%runs(self%run_count) = run
        self%seq = self%seq + 1
        self%runs(self%run_count)%seq = self%seq
    end subroutine frame_append_run

    subroutine frame_append_rect(self, rect)
        class(ui_frame_t), intent(inout) :: self
        type(ui_rect_t), intent(in) :: rect
        type(ui_rect_t), allocatable :: grown(:)
        if (.not. allocated(self%rects)) allocate(self%rects(64))
        if (self%rect_count >= size(self%rects)) then
            allocate(grown(2 * size(self%rects)))
            grown(1:self%rect_count) = self%rects(1:self%rect_count)
            call move_alloc(grown, self%rects)
        end if
        self%rect_count = self%rect_count + 1
        self%rects(self%rect_count) = rect
        self%seq = self%seq + 1
        self%rects(self%rect_count)%seq = self%seq
    end subroutine frame_append_rect

    subroutine frame_append_path(self, xy, closed, fill, stroke, width)
        class(ui_frame_t), intent(inout) :: self
        real, intent(in) :: xy(:, :)
        logical, intent(in) :: closed
        integer(int32), intent(in) :: fill, stroke
        real, intent(in) :: width
        type(ui_path_t), allocatable :: grown(:)
        real, allocatable :: more(:, :)
        integer :: n
        n = size(xy, 2)
        if (.not. allocated(self%paths)) allocate(self%paths(16), self%path_xy(2, 256))
        if (self%path_count >= size(self%paths)) then
            allocate(grown(2 * size(self%paths)))
            grown(1:self%path_count) = self%paths(1:self%path_count)
            call move_alloc(grown, self%paths)
        end if
        if (self%point_count + n > size(self%path_xy, 2)) then
            allocate(more(2, 2 * (self%point_count + n)))
            more(:, 1:self%point_count) = self%path_xy(:, 1:self%point_count)
            call move_alloc(more, self%path_xy)
        end if
        self%path_xy(:, self%point_count + 1:self%point_count + n) = xy
        self%path_count = self%path_count + 1
        self%paths(self%path_count) = ui_path_t(first=self%point_count + 1, count=n, closed=closed, &
            fill=fill, stroke=stroke, width=width)
        self%seq = self%seq + 1
        self%paths(self%path_count)%seq = self%seq
        self%point_count = self%point_count + n
    end subroutine frame_append_path

    integer function frame_append_label(self, label) result(index)
        class(ui_frame_t), intent(inout) :: self
        type(ui_label_t), intent(in) :: label
        type(ui_label_t), allocatable :: grown(:)

        if (.not. allocated(self%labels)) allocate(self%labels(64))
        if (self%label_count >= size(self%labels)) then
            allocate(grown(2 * size(self%labels)))
            grown(1:self%label_count) = self%labels(1:self%label_count)
            call move_alloc(grown, self%labels)
        end if
        self%label_count = self%label_count + 1
        self%labels(self%label_count) = label
        index = self%label_count
    end function frame_append_label

    integer function frame_append(self, node) result(index)
        !! Append a node; a non-empty id is indexed for `find` (callers reject
        !! duplicate ids before appending).
        class(ui_frame_t), intent(inout) :: self
        type(ui_node_t), intent(in) :: node

        type(ui_node_t), allocatable :: grown(:)
        integer :: new_capacity

        if (.not. allocated(self%nodes)) allocate(self%nodes(64))
        if (.not. allocated(self%buckets)) then
            allocate(self%buckets(256))
            self%buckets = 0
        end if
        if (self%count >= size(self%nodes)) then
            new_capacity = max(64, 2 * size(self%nodes))
            allocate(grown(new_capacity))
            if (self%count > 0) grown(1:self%count) = self%nodes(1:self%count)
            call move_alloc(grown, self%nodes)
        end if

        self%count = self%count + 1
        self%nodes(self%count) = node
        ! Every node carries a text, so readers need not check.
        if (.not. allocated(self%nodes(self%count)%text)) self%nodes(self%count)%text = ""
        index = self%count
        if (len_trim(node%id) == 0) return
        if (4 * self%count > 3 * size(self%buckets)) call rehash(self, &
            4 * size(self%buckets))
        call insert(self, index)
    end function frame_append

    integer function frame_find(self, id) result(index)
        !! Index of the node with identity `id` (0 when absent).
        class(ui_frame_t), intent(in) :: self
        character(*), intent(in) :: id
        integer :: b, mask

        index = 0
        if (.not. allocated(self%buckets) .or. len_trim(id) == 0) return
        mask = size(self%buckets) - 1
        b = text_hash(id, mask)
        do
            if (self%buckets(b + 1) == 0) return
            if (self%buckets(b + 1) <= self%count) then
                if (self%nodes(self%buckets(b + 1))%id == id) then
                    index = self%buckets(b + 1)
                    return
                end if
            end if
            b = iand(b + 1, mask)
        end do
    end function frame_find

    subroutine insert(self, index)
        type(ui_frame_t), intent(inout) :: self
        integer, intent(in) :: index
        integer :: b, mask

        mask = size(self%buckets) - 1
        b = text_hash(self%nodes(index)%id, mask)
        do while (self%buckets(b + 1) /= 0)
            b = iand(b + 1, mask)
        end do
        self%buckets(b + 1) = index
    end subroutine insert

    subroutine rehash(self, buckets)
        type(ui_frame_t), intent(inout) :: self
        integer, intent(in) :: buckets
        integer :: i

        deallocate(self%buckets)
        allocate(self%buckets(buckets))
        self%buckets = 0
        do i = 1, self%count
            if (len_trim(self%nodes(i)%id) > 0) call insert(self, i)
        end do
    end subroutine rehash

end module fortui_frame
