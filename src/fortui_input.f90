module fortui_input
    !! Backend-neutral input snapshot and routing against the previous semantic frame.
    use fortui_frame, only: ui_frame_t, UI_MENU_ITEM, UI_SEPARATOR
    use fortui_layout, only: KIND_POPUP, KIND_TOASTS, LAYER_PAGE, LAYER_FLOAT, LAYER_MODAL
    use fortui_text, only: utf8_decode
    implicit none
    private

    ! Backend-neutral named keys. Printable characters arrive as typed text.
    integer, parameter, public :: KEY_NONE = 0
    integer, parameter, public :: KEY_ENTER = 1
    integer, parameter, public :: KEY_ESCAPE = 2
    integer, parameter, public :: KEY_TAB = 3
    integer, parameter, public :: KEY_BACKSPACE = 4
    integer, parameter, public :: KEY_DELETE = 5
    integer, parameter, public :: KEY_HOME = 6
    integer, parameter, public :: KEY_END = 7
    integer, parameter, public :: KEY_ARROW_LEFT = 8
    integer, parameter, public :: KEY_ARROW_RIGHT = 9
    integer, parameter, public :: KEY_ARROW_UP = 10
    integer, parameter, public :: KEY_ARROW_DOWN = 11
    integer, parameter, public :: KEY_PAGE_UP = 12
    integer, parameter, public :: KEY_PAGE_DOWN = 13
    integer, parameter, public :: KEY_SPACE = 14
    integer, parameter, public :: KEY_INSERT = 15
    ! Function keys KEY_F1 + k - 1 for Fk, k = 1..12.
    integer, parameter, public :: KEY_F1 = 16, KEY_F12 = 27
    integer, parameter, public :: KEY_LAST = KEY_F12
    integer, parameter, public :: MAX_FRAME_KEYS = 32
    !> Kinds of pointer: what moves the primary pointer.
    ! What the pressed pointer carries (ui_drag): a text, or the paths of files, one per line
    integer, parameter, public :: UI_DRAG_NOTHING = 0, UI_DRAG_TEXT = 1, UI_DRAG_FILES = 2
    integer, parameter, public :: POINTER_MOUSE = 0, POINTER_PEN = 1, POINTER_TOUCH = 2
    integer, parameter, public :: MAX_SAMPLES = 512, MAX_TOUCHES = 10
    integer, parameter, public :: MAX_FRAME_TEXT = 256
    ! Semantic events from hosts whose controls handle input themselves (the
    ! browser): the element they concern is known, so no pointer routing is needed.
    integer, parameter, public :: HOST_ACTIVATE = 1, HOST_FOCUS = 2, HOST_BLUR = 3, &
        HOST_VALUE = 4, HOST_SUBMIT = 5, HOST_DISMISS = 6
    integer, parameter, public :: MAX_HOST_EVENTS = 16

    type, public :: host_event_t
        integer :: kind = 0
        character(len=96) :: id = ""
        character(len=:), allocatable :: value
    end type host_event_t
    ! Modifiers of a key press. In a chord, MOD_PRIMARY is the platform's command
    ! modifier: Cmd on macOS, Ctrl elsewhere.
    integer, parameter, public :: MOD_CTRL = 1, MOD_ALT = 2, MOD_SHIFT = 4, MOD_META = 8, &
        MOD_PRIMARY = 16
    ! What the control with the focus does itself with unmodified keys: nothing;
    ! Enter and Space (a button); also the navigation keys (a slider); all but
    ! ArrowUp, ArrowDown, Enter and Escape (a text field of one line); all but
    ! Escape (a text field of several lines); Enter and the navigation keys (a
    ! list, which leaves Space to the application).
    integer, parameter, public :: FOCUS_UNKNOWN = -1, FOCUS_PLAIN = 0, FOCUS_CONTROL = 1, &
        FOCUS_RANGE = 2, FOCUS_FIELD = 3, FOCUS_EDITOR = 4, FOCUS_TERMINAL = 5, &
        FOCUS_LIST = 6, FOCUS_DOCUMENT = 7
    ! Answer to a host that asks about a key press before its own default action.
    integer, parameter, public :: CLAIM_DELIVER = 1, CLAIM_PREVENT = 2
    ! Presses waiting for their frame; further ones are dropped.
    integer, parameter, public :: MAX_PENDING_PRESSES = 1024
    ! The second key of a chord such as "g o" follows the first within this time.
    double precision, parameter, public :: CHORD_SECONDS = 1.0d0

    type, public :: key_press_t
        !! A key press with its modifiers: a named key (KEY_*) or the code point
        !! of the character it types.
        integer :: key = KEY_NONE
        integer :: code = 0
        integer :: mods = 0
        logical :: repeat = .false.
        ! The command modifier of the host is Meta (macOS).
        logical :: mac = .false.
        ! FOCUS_* as the host saw it, or FOCUS_UNKNOWN: the runtime's own focus.
        integer :: focus = FOCUS_UNKNOWN
        double precision :: time = 0.0d0
        ! Set when the press is sorted, once: used by the focused control
        ! itself, a press some chord of the last frame presses, or the second
        ! key of a chord whose first key is kept here.
        logical :: sorted = .false.
        logical :: consumed = .false.
        ! Where the character's text starts in the frame's text (bytes before
        ! it), or -1 for a key that types none.
        integer :: text_at = -1
        ! Named keys for the widgets that came before it in its frame.
        integer :: keys_before = 0
        logical :: wanted = .false.
        logical :: final = .false.
        integer :: first_key = KEY_NONE
        integer :: first_code = 0
        integer :: first_mods = 0
    end type key_press_t

    type, public :: chord_t
        !! One key, or two keys in a row; steps = 0 is no chord.
        integer :: steps = 0
        integer :: key(2) = KEY_NONE
        integer :: code(2) = 0
        integer :: mods(2) = 0
        logical :: repeat = .false.
    end type chord_t

    type, public :: key_track_t
        !! The press a following one may complete a chord with.
        logical :: armed = .false.
        type(key_press_t) :: prev
    end type key_track_t

    real, parameter, public :: DRAG_THRESHOLD = 4.0
    real, parameter, public :: DOUBLE_CLICK_SECONDS = 0.4
    real, parameter, public :: DOUBLE_CLICK_DISTANCE = 6.0

    type, public :: input_state_t
        ! What the focused control of the last frame does with keys itself
        ! (FOCUS_*), for hosts that ask about a key before the next frame.
        integer :: focus_level = FOCUS_PLAIN
        logical :: canvas_keyboard = .false.
        ! Host window in logical units and framebuffer pixels per unit; persistent.
        integer :: width = 1
        integer :: height = 1
        real :: scale = 1.0
        ! Positional uncertainty of the pointer in logical units (half a terminal
        ! cell for cell-based mice); hit tests may widen their tolerance by it.
        real :: pointer_slop = 0.0
        real :: pointer_x = -1.0
        real :: pointer_y = -1.0
        real :: pointer_dx = 0.0
        real :: pointer_dy = 0.0
        logical :: pointer_down = .false.
        logical :: pointer_pressed = .false.
        logical :: pointer_released = .false.
        ! What moves the primary pointer, its pressure (0 to 1; 0.5 for a
        ! pressed mouse button) and a pen's tilt in degrees.
        integer :: pointer_kind = POINTER_MOUSE
        real :: pressure = 0.0
        real :: tilt_x = 0.0, tilt_y = 0.0
        ! Every position of the primary pointer since the last frame (x, y,
        ! pressure, seconds), as hosts coalesce them: what ink needs.
        integer :: sample_count = 0
        real :: samples(4, MAX_SAMPLES) = 0.0
        ! Fingers on the screen. The first one is the primary pointer; with a
        ! second one they form a gesture (pinch and pan) and no longer press.
        integer :: touch_count = 0
        integer :: touch_id(MAX_TOUCHES) = 0
        real :: touch_x(MAX_TOUCHES) = 0.0, touch_y(MAX_TOUCHES) = 0.0
        logical :: gesture = .false.
        ! Gesture of this frame: scale factor and movement of the centre.
        real :: pinch = 1.0, pan_dx = 0.0, pan_dy = 0.0
        real :: gesture_x = 0.0, gesture_y = 0.0
        integer :: scroll_y = 0
        ! Modifier keys held now (MOD_*), for pointer gestures such as Ctrl+click.
        integer :: mods_down = 0
        ! The middle button went down / up in this frame (X11 paste, programs
        ! that take the mouse).
        logical :: middle_pressed = .false., middle_released = .false.
        ! The secondary (right) button went down in this frame, at the pointer.
        logical :: secondary_pressed = .false.
        ! What is carried above this window (UI_DRAG_*), what was let go in this
        ! frame at the pointer, and what this window carries itself, where the
        ! host does not.
        integer :: drag_over = UI_DRAG_NOTHING, dropped = UI_DRAG_NOTHING, load_kind = UI_DRAG_NOTHING
        character(len=:), allocatable :: drop_text, load
        ! The tag of the item chosen in the system menu bar in this frame (0: none).
        integer :: menu_tag = 0
        real :: wheel = 0.0
        real :: wheel_x = 0.0
        integer :: key_count = 0
        integer :: keys(MAX_FRAME_KEYS) = KEY_NONE
        ! Typed-text length when each key arrived, preserving key/text ordering.
        integer :: key_text_pos(MAX_FRAME_KEYS) = 0
        integer :: key_mods(MAX_FRAME_KEYS) = 0
        character(len=MAX_FRAME_TEXT) :: text = ""
        integer :: text_len = 0
        ! Text typed after a key that pressed a chord, for the next frame: that
        ! chord may move the focus into the field the text is meant for.
        character(len=MAX_FRAME_TEXT) :: later = ""
        integer :: later_len = 0
        logical :: resized = .false.
        double precision :: time = 0.0d0
        ! When the frame's clicks happened at the earliest: before `time` if the program was busy.
        double precision :: click_time = 0.0d0
        real :: press_x = 0.0
        real :: press_y = 0.0
        logical :: drag_exceeded = .false.
        character(len=96) :: click_id = ""
        character(len=96) :: double_click_id = ""
        character(len=96) :: last_click_id = ""
        double precision :: last_click_time = -1.0d9
        real :: last_click_x = 0.0
        real :: last_click_y = 0.0
        character(len=96) :: focus_id = ""
        ! What had the focus when a dialog opened, which gets it back.
        character(len=96) :: focus_behind = ""
        ! The layer under the pointer: nothing below it is hovered.
        integer :: hover_layer = LAYER_PAGE
        character(len=96) :: active_id = ""
        character(len=96) :: activated_id = ""
        character(len=96) :: scroll_id = ""
        integer :: host_count = 0
        type(host_event_t) :: host(MAX_HOST_EVENTS)
        ! Key presses for shortcuts, oldest first. The first press_shown are the
        ! ones of this frame; the others wait, so that a frame has at most one
        ! press the application wants and they come in the order typed.
        integer :: press_count = 0
        integer :: press_shown = 0
        type(key_press_t), allocatable :: presses(:)
        ! Chords asked for in the frame being composed, and those of the last
        ! presented frame, which decide what a host keeps from its default action.
        type(chord_t), allocatable :: chords(:), claimed(:)
        integer :: chord_count = 0
        integer :: claimed_count = 0
        ! Chord progress over all presses in the order they happened.
        type(key_track_t) :: track
    end type input_state_t

    public :: input_drag_over, input_drop, input_carry, hit_test
    public :: input_begin_frame, input_update_pointer, input_scroll, input_pinch, input_set_key
    public :: input_pointer_event
    public :: input_route, input_activated, input_focused, input_active
    public :: input_hovered, input_key_arrived, input_steps
    public :: input_type_text, input_set_time, input_wheel_for, input_wheel_x_for, input_has_events
    public :: input_host_event, input_apply_host, input_host_value, input_host_submitted
    public :: input_host_dismissed, input_swallow_keys
    public :: input_key_press, input_widget_key, input_sort_presses, input_shortcut, input_commit_chords
    public :: input_host_key, input_claims, chord_parse, input_presses_wait

contains

    subroutine input_begin_frame(input)
        type(input_state_t), intent(inout) :: input
        integer :: i

        input%pointer_dx = 0.0
        input%pointer_dy = 0.0
        input%sample_count = 0
        input%pinch = 1.0
        input%pan_dx = 0.0
        input%pan_dy = 0.0
        input%pointer_pressed = .false.
        input%middle_pressed = .false.
        input%middle_released = .false.
        input%dropped = UI_DRAG_NOTHING
        input%menu_tag = 0
        input%secondary_pressed = .false.
        input%pointer_released = .false.
        input%scroll_y = 0
        input%wheel = 0.0
        input%wheel_x = 0.0
        input%key_count = 0
        input%text_len = input%later_len
        if (input%later_len > 0) input%text(1:input%later_len) = input%later(1:input%later_len)
        input%later_len = 0
        input%resized = .false.
        input%activated_id = ""
        input%scroll_id = ""
        input%click_id = ""
        input%double_click_id = ""
        input%host_count = 0
        ! The presses the last frame saw are done; those that waited stay.
        do i = input%press_shown + 1, input%press_count
            input%presses(i - input%press_shown) = input%presses(i)
        end do
        input%press_count = input%press_count - input%press_shown
        input%press_shown = 0
    end subroutine input_begin_frame

    logical function input_has_events(input)
        !! Whether this frame's input could change presentation (idle-wait decision).
        type(input_state_t), intent(in) :: input
        input_has_events = abs(input%pointer_dx) > 0.0 .or. &
            abs(input%pointer_dy) > 0.0 .or. input%pointer_pressed .or. &
            input%pointer_released .or. abs(input%wheel) > 0.0 .or. &
            abs(input%wheel_x) > 0.0 .or. input%pinch /= 1.0 .or. &
            input%key_count > 0 .or. input%text_len > 0 .or. input%resized .or. &
            input%host_count > 0 .or. input%press_count > 0 .or. input%dropped > 0
    end function input_has_events

    pure logical function input_presses_wait(input) result(waiting)
        !! Whether presses wait for a frame after this one.
        type(input_state_t), intent(in) :: input
        waiting = input%press_count > input%press_shown
    end function input_presses_wait

    subroutine input_type_text(input, utf8)
        !! Append committed UTF-8 text typed during this frame.
        type(input_state_t), intent(inout) :: input
        character(*), intent(in) :: utf8
        integer :: n, at, cp, nbytes, count

        n = min(len(utf8), MAX_FRAME_TEXT - input%text_len)
        if (n <= 0) return
        input%text(input%text_len + 1:input%text_len + n) = utf8(1:n)
        input%text_len = input%text_len + n
        ! Every typed character is also a key press; Space is the named key.
        at = 1
        do while (at <= n)
            call utf8_decode(utf8(1:n), at, cp, nbytes)
            if (cp > 32 .and. cp /= 127) then
                count = input%press_count
                call input_key_press(input, KEY_NONE, cp, 0)
                if (input%press_count > count) input%presses(input%press_count)%text_at = &
                    input%text_len - n + at - 1
            end if
            at = at + nbytes
        end do
    end subroutine input_type_text

    subroutine input_set_time(input, seconds)
        type(input_state_t), intent(inout) :: input
        double precision, intent(in) :: seconds
        input%time = seconds
        input%click_time = seconds
    end subroutine input_set_time

    real function input_wheel_for(input, id)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id

        input_wheel_for = 0.0
        if (len_trim(input%scroll_id) > 0 .and. trim(input%scroll_id) == trim(id)) &
            input_wheel_for = input%wheel
    end function input_wheel_for

    real function input_wheel_x_for(input, id)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id

        input_wheel_x_for = 0.0
        if (len_trim(input%scroll_id) > 0 .and. trim(input%scroll_id) == trim(id)) &
            input_wheel_x_for = input%wheel_x
    end function input_wheel_x_for

    subroutine input_drag_over(input, x, y, kind)
        !! Something is carried over this place, UI_DRAG_NOTHING: no longer.
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y
        integer, intent(in) :: kind
        input%drag_over = kind
        if (kind /= UI_DRAG_NOTHING) then
            call input_update_pointer(input, x, y, input%pointer_down)
        else if (.not. input%pointer_down) then
            call input_update_pointer(input, -1.0, -1.0, .false.)
        end if
    end subroutine input_drag_over

    subroutine input_drop(input, x, y, kind, text)
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y
        integer, intent(in) :: kind
        character(*), intent(in) :: text
        call input_update_pointer(input, x, y, input%pointer_down)
        input%drag_over = UI_DRAG_NOTHING
        input%dropped = kind
        input%drop_text = text
    end subroutine input_drop

    subroutine input_carry(input)
        !! What this window carries itself follows the pointer until the button
        !! comes up or Escape gives it up.
        type(input_state_t), intent(inout) :: input
        integer :: kind
        kind = input%load_kind
        if (kind == UI_DRAG_NOTHING) return
        input%drag_over = kind
        if (input_key_arrived(input, KEY_ESCAPE)) kind = UI_DRAG_NOTHING
        if (kind /= UI_DRAG_NOTHING .and. input%pointer_down) return
        input%load_kind = UI_DRAG_NOTHING
        input%drag_over = UI_DRAG_NOTHING
        if (kind /= UI_DRAG_NOTHING) call input_drop(input, input%pointer_x, input%pointer_y, kind, input%load)
    end subroutine input_carry

    subroutine input_update_pointer(input, x, y, down, pressed)
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y
        logical, intent(in) :: down
        logical, intent(in), optional :: pressed

        logical :: was_down

        was_down = input%pointer_down
        if (input%pointer_x >= 0.0) then
            input%pointer_dx = input%pointer_dx + x - input%pointer_x
            input%pointer_dy = input%pointer_dy + y - input%pointer_y
        end if

        input%pointer_x = x
        input%pointer_y = y
        input%pointer_down = down
        if (present(pressed)) input%pointer_pressed = input%pointer_pressed .or. pressed
        if (.not. was_down .and. down) input%pointer_pressed = .true.
        if (was_down .and. .not. down) input%pointer_released = .true.
        if (down .and. .not. was_down) then
            input%press_x = x
            input%press_y = y
            input%drag_exceeded = .false.
        else if (down) then
            if (abs(x - input%press_x) > DRAG_THRESHOLD .or. &
                abs(y - input%press_y) > DRAG_THRESHOLD) input%drag_exceeded = .true.
        end if
    end subroutine input_update_pointer

    subroutine input_pointer_event(input, x, y, down, kind, pressure, tilt_x, tilt_y, id)
        !! A pointer event with its kind, pressure, tilt and identity (fingers
        !! have one each). Mouse and pen move the primary pointer. The first
        !! finger does too, until a second one arrives: from then on the
        !! fingers form a gesture that scales and pans, the primary pointer is
        !! let go without a click, and nothing presses until all are lifted.
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y, pressure, tilt_x, tilt_y
        logical, intent(in) :: down
        integer, intent(in) :: kind, id
        integer :: k
        real :: cx0, cy0, d0, cx1, cy1, d1
        logical :: had_two

        if (kind /= POINTER_TOUCH) then
            input%pointer_kind = kind
            input%pressure = pressure
            input%tilt_x = tilt_x
            input%tilt_y = tilt_y
            call input_update_pointer(input, x, y, down)
            call add_sample(input, x, y, pressure)
            return
        end if
        had_two = input%touch_count >= 2
        if (had_two) call two_touches(input, cx0, cy0, d0)
        k = findloc(input%touch_id(1:input%touch_count), id, 1)
        if (down) then
            if (k == 0 .and. input%touch_count < MAX_TOUCHES) then
                input%touch_count = input%touch_count + 1
                k = input%touch_count
                input%touch_id(k) = id
            end if
            if (k > 0) then
                input%touch_x(k) = x
                input%touch_y(k) = y
            end if
        else if (k > 0) then
            input%touch_id(k:input%touch_count - 1) = input%touch_id(k + 1:input%touch_count)
            input%touch_x(k:input%touch_count - 1) = input%touch_x(k + 1:input%touch_count)
            input%touch_y(k:input%touch_count - 1) = input%touch_y(k + 1:input%touch_count)
            input%touch_count = input%touch_count - 1
        end if
        if (input%touch_count >= 2) then
            if (.not. input%gesture) then
                ! The first finger's press becomes part of the gesture.
                input%gesture = .true.
                input%pointer_down = .false.
                input%pointer_pressed = .false.
                input%pointer_released = .false.
                input%active_id = ""
            end if
            call two_touches(input, cx1, cy1, d1)
            if (had_two .and. d0 > 0.0) then
                input%pinch = input%pinch * d1 / d0
                input%pan_dx = input%pan_dx + cx1 - cx0
                input%pan_dy = input%pan_dy + cy1 - cy0
            end if
            input%gesture_x = cx1
            input%gesture_y = cy1
            return
        end if
        if (input%gesture) then
            if (input%touch_count == 0) input%gesture = .false.
            return
        end if
        input%pointer_kind = POINTER_TOUCH
        input%pressure = pressure
        input%tilt_x = 0.0
        input%tilt_y = 0.0
        call input_update_pointer(input, x, y, down)
        call add_sample(input, x, y, pressure)
    end subroutine input_pointer_event

    subroutine two_touches(input, cx, cy, d)
        type(input_state_t), intent(in) :: input
        real, intent(out) :: cx, cy, d
        cx = 0.5 * (input%touch_x(1) + input%touch_x(2))
        cy = 0.5 * (input%touch_y(1) + input%touch_y(2))
        d = sqrt((input%touch_x(1) - input%touch_x(2))**2 + (input%touch_y(1) - input%touch_y(2))**2)
    end subroutine two_touches

    subroutine add_sample(input, x, y, pressure)
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y, pressure
        if (input%sample_count >= MAX_SAMPLES) return
        input%sample_count = input%sample_count + 1
        input%samples(:, input%sample_count) = [x, y, pressure, real(input%time)]
    end subroutine add_sample

    subroutine input_scroll(input, amount, wheel, wheel_x)
        !! Record wheel motion: integer notches and, optionally, precise wheel steps.
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: amount
        real, intent(in), optional :: wheel, wheel_x
        input%scroll_y = input%scroll_y + amount
        if (present(wheel)) then
            input%wheel = input%wheel + wheel
        else
            input%wheel = input%wheel + real(amount)
        end if
        if (present(wheel_x)) input%wheel_x = input%wheel_x + wheel_x
    end subroutine input_scroll

    subroutine input_pinch(input, x, y, factor)
        !! Record a trackpad/touch magnification gesture centred at (x, y).
        type(input_state_t), intent(inout) :: input
        real, intent(in) :: x, y, factor
        if (factor <= 0.0 .or. factor == 1.0) return
        input%pinch = input%pinch * factor
        input%gesture_x = x
        input%gesture_y = y
    end subroutine input_pinch

    subroutine input_set_key(input, key)
        !! Record a named key (KEY_*); KEY_NONE and unknown values are ignored.
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: key

        call input_key_press(input, key, 0, 0, widgets=.true.)
    end subroutine input_set_key

    subroutine input_key_press(input, key, code, mods, repeat, focus, mac, widgets)
        !! Record a key press for shortcuts: a named key (KEY_*), or KEY_NONE and
        !! the code point of the typed character, with its MOD_* modifiers.
        !! `focus` is what the host knows about the control with the focus,
        !! `mac` that its command modifier is Meta. With `widgets` a named key
        !! also goes to the widgets, as input_set_key delivers it.
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: key, code, mods
        logical, intent(in), optional :: repeat, mac, widgets
        integer, intent(in), optional :: focus
        type(key_press_t) :: p

        if (key < KEY_NONE .or. key > KEY_LAST) return
        if (key == KEY_NONE .and. code <= 32) return
        if (present(widgets)) then
            if (widgets) call input_widget_key(input, key, mods)
        end if
        p%key = key
        if (key == KEY_NONE) p%code = code
        p%mods = iand(mods, MOD_CTRL + MOD_ALT + MOD_SHIFT + MOD_META)
        call canonical(p%code, p%mods, .false.)
        ! where among the typed text a field's own command came
        if (edits_text(p%code, p%mods)) p%text_at = input%text_len
        p%keys_before = input%key_count
        if (present(repeat)) p%repeat = repeat
        if (present(mac)) p%mac = mac
        if (present(focus)) p%focus = focus
        call add_press(input, p)
    end subroutine input_key_press

    subroutine input_widget_key(input, key, mods)
        !! A named key (KEY_*) for the widgets of this frame only, for a host
        !! whose press is already with the shortcuts (input_claims).
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: key
        integer, intent(in), optional :: mods

        if (key <= KEY_NONE .or. key > KEY_LAST) return
        if (input%key_count >= MAX_FRAME_KEYS) return
        input%key_count = input%key_count + 1
        input%keys(input%key_count) = key
        input%key_mods(input%key_count) = 0
        if (present(mods)) input%key_mods(input%key_count) = mods
        input%key_text_pos(input%key_count) = input%text_len
    end subroutine input_widget_key

    subroutine add_press(input, p)
        type(input_state_t), intent(inout) :: input
        type(key_press_t), intent(in) :: p
        type(key_press_t), allocatable :: grown(:)
        integer :: i

        if (input%press_count >= MAX_PENDING_PRESSES) return
        if (.not. allocated(input%presses)) allocate (input%presses(32))
        if (input%press_count >= size(input%presses)) then
            allocate (grown(2 * size(input%presses)))
            do i = 1, input%press_count
                grown(i) = input%presses(i)
            end do
            call move_alloc(grown, input%presses)
        end if
        input%press_count = input%press_count + 1
        input%presses(input%press_count) = p
    end subroutine add_press

    pure subroutine canonical(code, mods, chord)
        !! One spelling for a character with modifiers. Alone or with Shift it is
        !! the character typed, so Shift says nothing more ("?", "G"); with
        !! another modifier a letter ignores case and Shift counts.
        integer, intent(inout) :: code, mods
        logical, intent(in) :: chord

        if (code == 0) return
        if (iand(mods, MOD_CTRL + MOD_ALT + MOD_META + MOD_PRIMARY) == 0) then
            if (iand(mods, MOD_SHIFT) == 0) return
            if (.not. chord) then
                mods = 0
            else if (code >= iachar('a') .and. code <= iachar('z')) then
                ! "shift+j" in a chord is the character J.
                code = code - 32
                mods = 0
            end if
        else if (code >= iachar('A') .and. code <= iachar('Z')) then
            code = code + 32
        end if
    end subroutine canonical

    pure function chord_parse(text) result(c)
        !! "j", "?", "Enter", "mod+k", "ctrl+shift+ArrowUp", or two of them
        !! separated by a space ("g o"). Modifiers are mod, ctrl, alt, shift and
        !! meta; keys are one character or Enter, Escape, Tab, Space, Backspace,
        !! Delete, Insert, Home, End, PageUp, PageDown, ArrowLeft, ArrowRight,
        !! ArrowUp, ArrowDown. Anything else gives steps = 0.
        character(*), intent(in) :: text
        type(chord_t) :: c
        integer :: a, b, n
        logical :: ok

        n = len_trim(text)
        a = 1
        do while (a <= n)
            if (text(a:a) == ' ') then
                a = a + 1
                cycle
            end if
            b = index(text(a:n), ' ')
            if (b == 0) then
                b = n
            else
                b = a + b - 2
            end if
            if (c%steps == 2) then
                c%steps = 0
                return
            end if
            c%steps = c%steps + 1
            call parse_step(text(a:b), c%key(c%steps), c%code(c%steps), c%mods(c%steps), ok)
            if (.not. ok) then
                c%steps = 0
                return
            end if
            a = b + 1
        end do
    end function chord_parse

    pure subroutine parse_step(token, key, code, mods, ok)
        character(*), intent(in) :: token
        integer, intent(out) :: key, code, mods
        logical, intent(out) :: ok
        integer :: a, i, m, cp, nbytes

        key = KEY_NONE
        code = 0
        mods = 0
        a = 1
        do
            ! A "+" that begins or ends what is left is the key itself.
            i = index(token(a:), '+')
            if (i <= 1 .or. a + i - 1 >= len(token)) exit
            select case (lower(token(a:a + i - 2)))
            case ('mod'); m = MOD_PRIMARY
            case ('ctrl'); m = MOD_CTRL
            case ('alt'); m = MOD_ALT
            case ('shift'); m = MOD_SHIFT
            case ('meta'); m = MOD_META
            case default; m = 0
            end select
            if (m == 0) exit
            mods = ior(mods, m)
            a = a + i
        end do
        call utf8_decode(token, a, cp, nbytes)
        if (a + nbytes - 1 == len(token)) then
            code = cp
            ok = cp > 32 .and. cp /= 127
            call canonical(code, mods, .true.)
            return
        end if
        select case (lower(token(a:)))
        case ('enter'); key = KEY_ENTER
        case ('escape'); key = KEY_ESCAPE
        case ('tab'); key = KEY_TAB
        case ('space'); key = KEY_SPACE
        case ('backspace'); key = KEY_BACKSPACE
        case ('delete'); key = KEY_DELETE
        case ('insert'); key = KEY_INSERT
        case ('home'); key = KEY_HOME
        case ('end'); key = KEY_END
        case ('pageup'); key = KEY_PAGE_UP
        case ('pagedown'); key = KEY_PAGE_DOWN
        case ('f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11', 'f12')
            key = iachar(token(len(token):len(token))) - iachar('0')
            if (len(token) - a == 2) key = key + 10
            key = KEY_F1 + key - 1
        case ('arrowleft'); key = KEY_ARROW_LEFT
        case ('arrowright'); key = KEY_ARROW_RIGHT
        case ('arrowup'); key = KEY_ARROW_UP
        case ('arrowdown'); key = KEY_ARROW_DOWN
        end select
        ok = key /= KEY_NONE
    end subroutine parse_step

    pure function lower(s) result(r)
        character(*), intent(in) :: s
        character(len=len(s)) :: r
        integer :: i

        r = s
        do i = 1, len(s)
            if (s(i:i) >= 'A' .and. s(i:i) <= 'Z') r(i:i) = achar(iachar(s(i:i)) + 32)
        end do
    end function lower

    pure logical function step_is(c, step, key, code, mods, mac) result(same)
        !! Whether step `step` of chord `c` is the key with these modifiers.
        type(chord_t), intent(in) :: c
        integer, intent(in) :: step, key, code, mods
        logical, intent(in) :: mac
        integer :: want

        want = c%mods(step)
        if (iand(want, MOD_PRIMARY) /= 0) then
            want = want - MOD_PRIMARY
            if (mac) then
                want = ior(want, MOD_META)
            else
                want = ior(want, MOD_CTRL)
            end if
        end if
        same = c%key(step) == key .and. c%code(step) == code .and. want == mods
    end function step_is

    pure logical function edits_text(code, mods) result(yes)
        !! Select all, copy, cut and paste, which a text field does itself.
        integer, intent(in) :: code, mods
        yes = .false.
        if (mods /= MOD_CTRL .and. mods /= MOD_META) return
        yes = any(code == iachar(['a', 'c', 'x', 'v']))
    end function edits_text

    pure logical function focus_uses(focus, key, code, mods) result(uses)
        !! Whether the control with the focus acts on the press itself. A press
        !! with Ctrl or Meta is its own only where it edits a text field.
        integer, intent(in) :: focus, key, code, mods

        uses = .false.
        ! A terminal takes everything but Ctrl+Shift and Meta chords, which
        ! stay with the application (copy, paste, new tab).
        if (focus == FOCUS_TERMINAL) then
            uses = iand(mods, MOD_META) == 0 .and. &
                iand(mods, MOD_CTRL + MOD_SHIFT) /= MOD_CTRL + MOD_SHIFT
            return
        end if
        if ((focus == FOCUS_FIELD .or. focus == FOCUS_EDITOR) .and. edits_text(code, mods)) uses = .true.
        if (iand(mods, MOD_CTRL + MOD_META) /= 0) return
        select case (focus)
        case (FOCUS_CONTROL)
            uses = key == KEY_ENTER .or. key == KEY_SPACE
        case (FOCUS_RANGE)
            uses = key == KEY_ENTER .or. key == KEY_SPACE .or. &
                (key >= KEY_HOME .and. key <= KEY_PAGE_DOWN)
        case (FOCUS_LIST)
            uses = key == KEY_ENTER .or. (key >= KEY_HOME .and. key <= KEY_PAGE_DOWN)
        case (FOCUS_FIELD)
            uses = key /= KEY_ARROW_UP .and. key /= KEY_ARROW_DOWN .and. &
                key /= KEY_ENTER .and. key /= KEY_ESCAPE
        case (FOCUS_EDITOR, FOCUS_DOCUMENT)
            uses = key /= KEY_ESCAPE
        end select
    end function focus_uses

    pure subroutine sort_press(chords, n, track, focus, p, claimed, repeats)
        !! Decides what press `p` is among the `n` chords: left to the control
        !! with the focus, the second key of a chord, or a key on its own.
        !! `claimed`: a chord has it as one of its keys; `repeats`: one that
        !! also wants its repeats.
        type(chord_t), intent(in) :: chords(:)
        integer, intent(in) :: n, focus
        type(key_track_t), intent(inout) :: track
        type(key_press_t), intent(inout) :: p
        logical, intent(out) :: claimed, repeats
        integer :: i, at

        claimed = .false.
        repeats = .false.
        p%final = .false.
        p%wanted = .false.
        p%sorted = .true.
        at = p%focus
        if (at == FOCUS_UNKNOWN) at = focus
        p%consumed = focus_uses(at, p%key, p%code, p%mods)
        if (p%consumed) then
            track%armed = .false.
            return
        end if
        if (track%armed .and. .not. p%repeat) then
            if (p%time - track%prev%time <= CHORD_SECONDS) then
                do i = 1, n
                    if (chords(i)%steps /= 2) cycle
                    if (step_is(chords(i), 1, track%prev%key, track%prev%code, &
                        track%prev%mods, track%prev%mac) .and. &
                        step_is(chords(i), 2, p%key, p%code, p%mods, p%mac)) p%final = .true.
                end do
            end if
        end if
        if (p%final) then
            p%first_key = track%prev%key
            p%first_code = track%prev%code
            p%first_mods = track%prev%mods
            track%armed = .false.
            claimed = .true.
            p%wanted = .true.
            return
        end if
        do i = 1, n
            if (.not. step_is(chords(i), 1, p%key, p%code, p%mods, p%mac)) cycle
            claimed = .true.
            if (chords(i)%steps == 1 .and. chords(i)%repeat) repeats = .true.
        end do
        p%wanted = claimed .and. (.not. p%repeat .or. repeats)
        if (.not. p%repeat) then
            track%prev = p
            track%armed = .true.
        end if
    end subroutine sort_press

    logical function presses_chord(input, p) result(presses)
        !! Whether a sorted press presses a chord of the last frame: it ends a
        !! chord of two keys, or is a chord of one key; the first key of two
        !! alone presses nothing.
        type(input_state_t), intent(in) :: input
        type(key_press_t), intent(in) :: p
        integer :: k
        presses = p%wanted .and. p%final
        if (presses .or. .not. p%wanted) return
        do k = 1, input%claimed_count
            if (input%claimed(k)%steps == 1 .and. step_is(input%claimed(k), 1, p%key, p%code, &
                p%mods, p%mac)) presses = .true.
        end do
    end function presses_chord

    subroutine input_sort_presses(input, focus, time)
        !! Sorts the presses a host did not sort at the key (input_claims)
        !! against the chords of the last presented frame, and decides which
        !! presses this frame sees: all up to the second the application wants,
        !! which waits for the next frame with those after it, so the
        !! application meets its keys one by one in the order typed (Space,
        !! then c, even when both arrived before one frame). `focus` (FOCUS_*)
        !! is the runtime's own focus.
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: focus
        double precision, intent(in) :: time
        logical :: claimed, repeats
        integer :: i, j, k

        input%press_shown = 0
        if (input%press_count == 0) return
        if (.not. allocated(input%claimed)) allocate (input%claimed(16))
        do i = 1, input%press_count
            if (input%presses(i)%sorted) cycle
            input%presses(i)%time = time
            call sort_press(input%claimed, input%claimed_count, input%track, focus, &
                input%presses(i), claimed, repeats)
        end do
        ! After a press that presses a chord, the rest waits: the chord may move
        ! the focus (c opens a dialog whose field the next keys are typed into).
        shown: do i = 1, input%press_count
            do k = 1, i - 1
                ! The second key of a two-key chord stays with its first.
                if (presses_chord(input, input%presses(k)) .and. .not. (k == i - 1 .and. &
                    input%presses(i)%final)) exit shown
            end do
            input%press_shown = i
        end do shown
        if (input%press_shown < input%press_count) input%presses(input%press_shown + 1:input%press_count)%keys_before = 0
        ! So does the text of the keys that wait.
        do i = input%press_shown + 1, input%press_count
            k = input%presses(i)%text_at
            if (k < 0 .or. k >= input%text_len) cycle
            input%later_len = input%text_len - k
            input%later(1:input%later_len) = input%text(k + 1:input%text_len)
            input%text_len = k
            do j = i, input%press_count
                if (input%presses(j)%text_at >= 0) &
                    input%presses(j)%text_at = input%presses(j)%text_at - k
            end do
            exit
        end do
    end subroutine input_sort_presses

    logical function input_shortcut(input, chord, repeat) result(pressed)
        !! Asks for `chord` in the frame being composed; true when it was pressed.
        type(input_state_t), intent(inout) :: input
        character(*), intent(in) :: chord
        logical, intent(in), optional :: repeat
        type(chord_t) :: c
        type(chord_t), allocatable :: grown(:)
        integer :: i, at

        pressed = .false.
        c = chord_parse(chord)
        if (c%steps == 0) return
        if (present(repeat)) c%repeat = repeat .and. c%steps == 1
        if (.not. allocated(input%chords)) allocate (input%chords(16))
        at = 0
        do i = 1, input%chord_count
            if (input%chords(i)%steps == c%steps .and. all(input%chords(i)%key == c%key) &
                .and. all(input%chords(i)%code == c%code) .and. &
                all(input%chords(i)%mods == c%mods)) at = i
        end do
        if (at > 0) then
            if (c%repeat) input%chords(at)%repeat = .true.
        else
            if (input%chord_count >= size(input%chords)) then
                allocate (grown(2 * size(input%chords)))
                grown(1:input%chord_count) = input%chords(1:input%chord_count)
                call move_alloc(grown, input%chords)
            end if
            input%chord_count = input%chord_count + 1
            input%chords(input%chord_count) = c
        end if
        do i = 1, input%press_shown
            associate (p => input%presses(i))
                if (p%consumed) cycle
                if (p%repeat .and. .not. c%repeat) cycle
                if (c%steps == 1) then
                    if (.not. p%final .and. step_is(c, 1, p%key, p%code, p%mods, p%mac)) &
                        pressed = .true.
                else if (p%final) then
                    if (step_is(c, 1, p%first_key, p%first_code, p%first_mods, p%mac) .and. &
                        step_is(c, 2, p%key, p%code, p%mods, p%mac)) pressed = .true.
                end if
            end associate
        end do
    end function input_shortcut

    subroutine input_commit_chords(input)
        !! The chords of the composed frame are the ones in force until the next.
        type(input_state_t), intent(inout) :: input
        integer :: n

        n = input%chord_count
        if (n == 0 .and. input%claimed_count == 0) return
        if (allocated(input%claimed)) then
            if (size(input%claimed) < n) deallocate (input%claimed)
        end if
        if (.not. allocated(input%claimed)) allocate (input%claimed(max(16, n)))
        if (n > 0) input%claimed(1:n) = input%chords(1:n)
        input%claimed_count = n
        input%chord_count = 0
    end subroutine input_commit_chords

    function input_host_key(key, flags, code) result(p)
        !! A key press as a host packs it into one event: the named key, the
        !! code point, and flags: MOD_* (1..8), 16 the command modifier is Meta,
        !! 32 a repeat, and FOCUS_* times 256.
        integer, intent(in) :: key, flags, code
        type(key_press_t) :: p

        p%key = key
        if (key == KEY_NONE) p%code = code
        p%mods = iand(flags, MOD_CTRL + MOD_ALT + MOD_SHIFT + MOD_META)
        call canonical(p%code, p%mods, .false.)
        p%mac = iand(flags, 16) /= 0
        p%repeat = iand(flags, 32) /= 0
        p%focus = min(iand(flags, 65280) / 256, FOCUS_EDITOR)
    end function input_host_key

    integer function input_claims(input, press, time) result(claim)
        !! For a host at the moment of a key, before its own default action:
        !! CLAIM_DELIVER when the application wants the press (it is a key of a
        !! chord of the last frame, or Escape, which is always the
        !! application's), plus CLAIM_PREVENT when the host's default action
        !! must not happen. Keys the focused control uses itself are neither,
        !! and Escape in a text field keeps its default. The host tells every
        !! key, so that chords of two keys follow the keys as they were pressed;
        !! a press the application wants is kept for the next frame as sorted
        !! here, and the host does not record it again.
        type(input_state_t), intent(inout) :: input
        type(key_press_t), intent(in) :: press
        double precision, intent(in) :: time
        type(key_press_t) :: p
        logical :: claimed, repeats

        claim = 0
        if (press%key < KEY_NONE .or. press%key > KEY_LAST) return
        if (press%key == KEY_NONE .and. press%code <= 32) return
        if (.not. allocated(input%claimed)) allocate (input%claimed(16))
        p = press
        p%time = time
        ! A canvas that takes the keyboard wants every key it uses itself, and
        ! the host's own action (scrolling, typing into the page) must not
        ! happen.
        if ((input%focus_level == FOCUS_TERMINAL .or. input%canvas_keyboard) .and. &
            p%focus <= FOCUS_PLAIN) then
            ! No element of the host's own uses the key: the canvas is focused.
            p%focus = FOCUS_TERMINAL
            call sort_press(input%claimed, input%claimed_count, input%track, FOCUS_TERMINAL, &
                p, claimed, repeats)
            if (p%consumed) then
                claim = CLAIM_DELIVER + CLAIM_PREVENT
                call add_press(input, p)
                return
            end if
            p = press
            p%time = time
        end if
        call sort_press(input%claimed, input%claimed_count, input%track, FOCUS_PLAIN, &
            p, claimed, repeats)
        if (claimed) then
            if (.not. p%repeat .or. repeats) claim = CLAIM_DELIVER
            if (p%key /= KEY_ESCAPE .or. p%focus < FOCUS_FIELD) claim = claim + CLAIM_PREVENT
        end if
        if (p%key == KEY_ESCAPE) claim = ior(claim, CLAIM_DELIVER)
        if (iand(claim, CLAIM_DELIVER) /= 0) call add_press(input, p)
    end function input_claims

    subroutine input_route(input, previous)
        type(input_state_t), intent(inout) :: input
        type(ui_frame_t), intent(in) :: previous

        integer :: hit, i, k

        ! Pointer capture ends when its node disappears or the button is up.
        if (len_trim(input%active_id) > 0) then
            if (previous%find(trim(input%active_id)) == 0) input%active_id = ""
        end if
        if (.not. input%pointer_down .and. &
            .not. input%pointer_released) input%active_id = ""

        input%hover_layer = layer_under(previous, input%pointer_x, input%pointer_y)
        call focus_for_dialog(input, previous)
        do k = 1, input%key_count
            if (input%keys(k) /= KEY_TAB) cycle
            i = 0
            if (len_trim(input%focus_id) > 0) i = previous%find(trim(input%focus_id))
            if (i > 0) then
                if (previous%nodes(i)%keyboard) exit
            end if
            i = neighbour(previous, i, merge(-1, 1, iand(input%key_mods(k), MOD_SHIFT) /= 0))
            if (i > 0) input%focus_id = previous%nodes(i)%id
        end do

        if (input%pointer_pressed) then
            hit = hit_test(previous, input%pointer_x, input%pointer_y, .true.)
            if (hit > 0) then
                input%active_id = previous%nodes(hit)%id
                if (previous%nodes(hit)%focusable) input%focus_id = previous%nodes(hit)%id
            else
                input%active_id = ""
            end if
        end if

        if (input%pointer_released) then
            hit = hit_test(previous, input%pointer_x, input%pointer_y, .true.)
            if (hit > 0) then
                if (trim(previous%nodes(hit)%id) == trim(input%active_id)) then
                    input%activated_id = previous%nodes(hit)%id
                    if (.not. input%drag_exceeded) call register_click(input)
                end if
            end if
            input%active_id = ""
        end if

        if ((input_key_arrived(input, KEY_ENTER) .or. input_key_arrived(input, KEY_SPACE)) &
            .and. len_trim(input%focus_id) > 0) then
            input%activated_id = input%focus_id
        end if

        if (input%scroll_y /= 0 .or. abs(input%wheel) > 0.0 .or. abs(input%wheel_x) > 0.0) then
            hit = hit_test(previous, input%pointer_x, input%pointer_y, .false.)
            if (hit > 0) input%scroll_id = previous%nodes(hit)%id
        end if
    end subroutine input_route

    pure integer function top_layer(frame) result(top)
        !! LAYER_MODAL while a dialog is open, which has the keyboard alone.
        type(ui_frame_t), intent(in) :: frame
        integer :: i
        top = LAYER_PAGE
        do i = 1, frame%count
            if (frame%nodes(i)%layer >= LAYER_MODAL) top = LAYER_MODAL
        end do
    end function top_layer

    pure integer function layer_under(frame, x, y) result(layer)
        type(ui_frame_t), intent(in) :: frame
        real, intent(in) :: x, y
        integer :: i
        layer = top_layer(frame)
        if (layer >= LAYER_MODAL) return
        do i = 1, frame%box_count
            if (frame%boxes(i)%kind /= KIND_POPUP .and. frame%boxes(i)%kind /= KIND_TOASTS) cycle
            associate (b => frame%boxes(i)%bounds)
                if (x >= b(1) .and. x < b(1) + b(3) .and. y >= b(2) .and. y < b(2) + b(4)) layer = LAYER_FLOAT
            end associate
        end do
    end function layer_under

    subroutine focus_for_dialog(input, frame)
        !! Keys do not reach what lies behind an open dialog. The control there
        !! that had the focus gets it back when the dialog closes.
        type(input_state_t), intent(inout) :: input
        type(ui_frame_t), intent(in) :: frame
        integer :: i
        i = 0
        if (len_trim(input%focus_id) > 0) i = frame%find(trim(input%focus_id))
        if (top_layer(frame) >= LAYER_MODAL) then
            if (i == 0) return
            if (frame%nodes(i)%layer >= LAYER_MODAL) return
            input%focus_behind = input%focus_id
            input%focus_id = ""
        else if (len_trim(input%focus_behind) > 0) then
            if (i == 0) input%focus_id = input%focus_behind
            input%focus_behind = ""
        end if
    end subroutine focus_for_dialog

    pure integer function neighbour(frame, from, step) result(next)
        !! The control the keyboard reaches after (`step` 1) or before (-1) node
        !! `from`, around the ends; 0: there is none.
        type(ui_frame_t), intent(in) :: frame
        integer, intent(in) :: from, step
        integer :: k, lowest
        lowest = top_layer(frame)
        next = from
        if (from == 0 .and. step < 0) next = 1
        do k = 1, frame%count
            next = modulo(next - 1 + step, frame%count) + 1
            associate (n => frame%nodes(next))
                if (n%focusable .and. .not. n%disabled .and. n%layer >= lowest) return
            end associate
        end do
        next = 0
    end function neighbour

    subroutine register_click(input)
        !! A click is press+release on one node without exceeding the drag threshold.
        type(input_state_t), intent(inout) :: input

        input%click_id = input%activated_id
        if (trim(input%last_click_id) == trim(input%click_id) .and. &
            input%click_time - input%last_click_time <= DOUBLE_CLICK_SECONDS .and. &
            abs(input%press_x - input%last_click_x) <= DOUBLE_CLICK_DISTANCE .and. &
            abs(input%press_y - input%last_click_y) <= DOUBLE_CLICK_DISTANCE) then
            input%double_click_id = input%click_id
            input%last_click_id = ""
            input%last_click_time = -1.0d9
        else
            input%last_click_id = input%click_id
            input%last_click_time = input%click_time
            input%last_click_x = input%press_x
            input%last_click_y = input%press_y
        end if
    end subroutine register_click

    integer function hit_test(frame, x, y, interactive_only) result(index)
        !! The node at (x, y): the topmost layer first, the last composed first;
        !! while a modal dialog is open only its nodes; never where a scroll
        !! container clips a node.
        type(ui_frame_t), intent(in) :: frame
        real, intent(in) :: x, y
        logical, intent(in) :: interactive_only
        integer :: i, layer, top, lowest

        index = 0
        if (frame%count == 0) return
        top = maxval(frame%nodes(1:frame%count)%layer)
        lowest = 0
        if (top >= 2) lowest = top
        do layer = top, lowest, -1
            do i = frame%count, 1, -1
                if (frame%nodes(i)%layer /= layer) cycle
                if (len_trim(frame%nodes(i)%id) == 0) cycle
                ! Menus take every press on them, also on disabled items and
                ! separators, without taking the focus.
                if (frame%nodes(i)%kind /= UI_MENU_ITEM .and. frame%nodes(i)%kind /= UI_SEPARATOR) then
                    if (interactive_only .and. .not. frame%nodes(i)%focusable) cycle
                    if (frame%nodes(i)%disabled) cycle
                end if
                if (.not. inside(frame%nodes(i)%x, frame%nodes(i)%y, frame%nodes(i)%width, &
                    frame%nodes(i)%height)) cycle
                if (frame%nodes(i)%clip(3) >= 0.0) then
                    if (.not. inside(frame%nodes(i)%clip(1), frame%nodes(i)%clip(2), &
                        frame%nodes(i)%clip(3), frame%nodes(i)%clip(4))) cycle
                end if
                index = i
                return
            end do
        end do

    contains

        logical function inside(rx, ry, rw, rh)
            real, intent(in) :: rx, ry, rw, rh
            inside = x >= rx .and. x < rx + rw .and. y >= ry .and. y < ry + rh
        end function inside

    end function hit_test

    logical function input_activated(input, id)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        input_activated = len_trim(input%activated_id) > 0 .and. &
            trim(input%activated_id) == trim(id)
    end function input_activated

    logical function input_focused(input, id)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        input_focused = len_trim(input%focus_id) > 0 .and. trim(input%focus_id) == trim(id)
    end function input_focused

    logical function input_active(input, id)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        input_active = len_trim(input%active_id) > 0 .and. trim(input%active_id) == trim(id)
    end function input_active

    logical function input_hovered(input, x, y, width, height)
        type(input_state_t), intent(in) :: input
        real, intent(in) :: x, y, width, height
        input_hovered = input%pointer_x >= x .and. input%pointer_x < x + width .and. &
            input%pointer_y >= y .and. input%pointer_y < y + height
    end function input_hovered

    subroutine input_swallow_keys(input)
        !! The keys, text and shortcuts of this frame taken by an open menu, so
        !! nothing composed after it sees them.
        type(input_state_t), intent(inout) :: input
        integer :: i
        input%key_count = 0
        input%text_len = 0
        input%text = ""
        do i = 1, input%press_shown
            input%presses(i)%consumed = .true.
        end do
    end subroutine input_swallow_keys

    logical function input_key_arrived(input, key)
        !! Whether `key` is among the keys of this frame.
        type(input_state_t), intent(in) :: input
        integer, intent(in) :: key
        input_key_arrived = any(input%keys(1:input%key_count) == key)
    end function input_key_arrived

    pure integer function input_steps(input, back, forward) result(steps)
        !! How far the keys of this frame move a mark: several of them can come
        !! before a slow frame. Those behind Enter or Space count no more, as
        !! that has chosen already.
        type(input_state_t), intent(in) :: input
        integer, intent(in) :: back, forward
        integer :: k
        steps = 0
        do k = 1, input%key_count
            if (input%keys(k) == KEY_ENTER .or. input%keys(k) == KEY_SPACE) return
            if (input%keys(k) == forward) steps = steps + 1
            if (input%keys(k) == back) steps = steps - 1
        end do
    end function input_steps


    subroutine input_host_event(input, kind, id, value)
        !! Record a semantic host event (HOST_*); extra events in one frame are
        !! dropped. A newer value takes the place of an older one: keys that
        !! arrive faster than frames must leave the latest text.
        type(input_state_t), intent(inout) :: input
        integer, intent(in) :: kind
        character(*), intent(in) :: id
        character(*), intent(in), optional :: value
        integer :: i

        if (kind == HOST_VALUE .and. present(value)) then
            do i = 1, input%host_count
                if (input%host(i)%kind /= HOST_VALUE .or. trim(input%host(i)%id) /= trim(id)) cycle
                input%host(i)%value = value
                return
            end do
        end if
        if (input%host_count >= MAX_HOST_EVENTS) return
        input%host_count = input%host_count + 1
        input%host(input%host_count)%kind = kind
        input%host(input%host_count)%id = id
        input%host(input%host_count)%value = ""
        if (present(value)) input%host(input%host_count)%value = value
    end subroutine input_host_event

    subroutine input_apply_host(input)
        !! Activation and focus from host events; values stay for their widgets.
        type(input_state_t), intent(inout) :: input
        integer :: i

        do i = 1, input%host_count
            associate(e => input%host(i))
                select case (e%kind)
                case (HOST_ACTIVATE)
                    input%activated_id = e%id
                    input%focus_id = e%id
                case (HOST_FOCUS)
                    input%focus_id = e%id
                case (HOST_BLUR)
                    if (trim(input%focus_id) == trim(e%id)) input%focus_id = ""
                end select
            end associate
        end do
    end subroutine input_apply_host

    logical function input_host_value(input, id, value) result(found)
        !! The last value the host reported for `id` in this frame.
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        character(len=:), allocatable, intent(inout) :: value
        integer :: i

        found = .false.
        do i = input%host_count, 1, -1
            if (input%host(i)%kind == HOST_VALUE .and. trim(input%host(i)%id) == trim(id)) then
                value = input%host(i)%value
                found = .true.
                return
            end if
        end do
    end function input_host_value

    logical function input_host_dismissed(input, id) result(found)
        !! Whether the host dismissed the popup of `id` (a press outside it).
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        integer :: i

        found = .false.
        do i = 1, input%host_count
            if (input%host(i)%kind == HOST_DISMISS .and. trim(input%host(i)%id) == trim(id)) &
                found = .true.
        end do
    end function input_host_dismissed

    logical function input_host_submitted(input, id) result(found)
        type(input_state_t), intent(in) :: input
        character(*), intent(in) :: id
        integer :: i

        found = .false.
        do i = 1, input%host_count
            if (input%host(i)%kind == HOST_SUBMIT .and. trim(input%host(i)%id) == trim(id)) &
                found = .true.
        end do
    end function input_host_submitted

end module fortui_input
