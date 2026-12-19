module fortui_capi
    !! The C interface of FortUI (include/fortui.h): the same immediate
    !! composition as the Fortran API, for C and for the foreign-function
    !! interfaces of other languages.
    !!
    !! Strings arrive as NUL-terminated UTF-8 and are copied during the call;
    !! a null pointer is an absent string. Strings leave through a buffer and
    !! its capacity: the result is the full length in bytes, and at most
    !! capacity - 1 bytes and a NUL are written. Values a widget edits are
    !! passed by pointer and changed in place. A width or height of 0 is the
    !! default, FORTUI_FILL (-1) fills; a negative gap is the default; a key of
    !! FORTUI_NO_KEY is none. Optional values become absent Fortran arguments
    !! through unallocated allocatables.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_int, c_int32_t, c_float, c_double, &
        c_char, c_size_t, c_funptr, c_null_char, c_associated, c_f_pointer
    use fortui
    use fortui_backends, only: ui_init_named
    use fortui_testing, only: ui_inject_key, ui_inject_text, ui_inject_pointer, ui_inject_wheel, &
        ui_inject_press, ui_node_rect, ui_node_text, ui_focused_id
    implicit none
    private
    ! Binding labels make these global for C; public keeps every compiler
    ! from giving them internal linkage.
    public :: fortui_abi_version, fortui_init, fortui_shutdown, fortui_frame_begin, &
        fortui_present, fortui_should_close, fortui_request_quit, fortui_request_frame, &
        fortui_wake_after, fortui_waker, fortui_time, fortui_set_theme, fortui_theme_name, &
        fortui_window_size, fortui_available, fortui_set_title, fortui_row_begin, fortui_row_end, &
        fortui_column_begin, fortui_column_end, fortui_split_begin, fortui_split_next, &
        fortui_split_end, fortui_scroll_begin, fortui_scroll_end, &
        fortui_virtual_list_begin, fortui_virtual_list_end, fortui_modal_begin, &
        fortui_modal_end, fortui_text, fortui_text_runs, fortui_button, fortui_checkbox, &
        fortui_slider_int, fortui_slider_real, fortui_tabs, fortui_list_box, &
        fortui_text_input, fortui_scroll_text, fortui_tree_view, fortui_menu, &
        fortui_dropdown, fortui_badge, fortui_toast, fortui_key_pressed, fortui_shortcut, &
        fortui_run_external, fortui_has_focus, fortui_group_begin, fortui_group_end, &
        fortui_focus, fortui_reveal, fortui_clipboard_set, fortui_clipboard_text, &
        fortui_test_key, fortui_test_press, fortui_test_text, fortui_test_pointer, &
        fortui_test_wheel, fortui_test_rect, fortui_test_text_of, fortui_test_focused

    !> Version of this interface; a binding refuses a library it does not match.
    integer(c_int), parameter :: ABI_VERSION = 2
    integer(c_int32_t), parameter :: NO_KEY = -huge(0_c_int32_t) - 1_c_int32_t
    !> Bits of a widget result: the value changed; the user submitted or
    !! activated it (Enter in a field, double click in a list).
    integer(c_int), parameter :: RESULT_CHANGED = 1, RESULT_SUBMITTED = 2
    !> With the modifiers of fortui_test_press: a repeat of a held key.
    integer, parameter :: PRESS_REPEAT = 256

    interface
        pure function c_strlen(s) result(n) bind(C, name="strlen")
            import :: c_ptr, c_size_t
            type(c_ptr), value :: s
            integer(c_size_t) :: n
        end function c_strlen
    end interface

contains

    ! --- conversions ------------------------------------------------------------------

    function str(p) result(s)
        !! The NUL-terminated string at `p`; empty for a null pointer.
        type(c_ptr), intent(in) :: p
        character(len=:), allocatable :: s
        character(kind=c_char), pointer :: chars(:)
        integer :: n, k

        if (.not. c_associated(p)) then
            s = ""
            return
        end if
        n = int(c_strlen(p))
        call c_f_pointer(p, chars, [n])
        allocate(character(len=n) :: s)
        do k = 1, n
            s(k:k) = chars(k)
        end do
    end function str

    subroutine opt_str(p, s)
        !! `s` allocated only for a non-null `p`: an absent optional string.
        type(c_ptr), intent(in) :: p
        character(len=:), allocatable, intent(out) :: s
        if (c_associated(p)) s = str(p)
    end subroutine opt_str

    subroutine str_array(p, n, a)
        !! The `n` strings of the pointer array `p`, blank-padded to the longest.
        type(c_ptr), intent(in) :: p
        integer(c_int), intent(in) :: n
        character(len=:), allocatable, intent(out) :: a(:)
        type(c_ptr), pointer :: items(:)
        integer :: k, longest

        longest = 1
        if (n <= 0 .or. .not. c_associated(p)) then
            allocate(character(len=1) :: a(0))
            return
        end if
        call c_f_pointer(p, items, [n])
        do k = 1, n
            if (c_associated(items(k))) longest = max(longest, int(c_strlen(items(k))))
        end do
        allocate(character(len=longest) :: a(n))
        do k = 1, n
            a(k) = str(items(k))
        end do
    end subroutine str_array

    integer(c_size_t) function put(s, buf, cap) result(n)
        !! Copy `s` into `buf` of `cap` bytes (NUL-terminated, cut at a UTF-8
        !! character boundary); the full length of `s`.
        character(*), intent(in) :: s
        type(c_ptr), intent(in) :: buf
        integer(c_size_t), intent(in) :: cap
        character(kind=c_char), pointer :: out(:)
        integer :: m, k

        n = len(s, kind=c_size_t)
        if (.not. c_associated(buf) .or. cap < 1) return
        call c_f_pointer(buf, out, [cap])
        m = int(min(n, cap - 1))
        ! A continuation byte (10xxxxxx) at the cut belongs to a cut character.
        if (m < len(s)) then
            do while (m > 0)
                if (iand(ichar(s(m + 1:m + 1)), 192) /= 128) exit
                m = m - 1
            end do
        end if
        do k = 1, m
            out(k) = s(k:k)
        end do
        out(m + 1) = c_null_char
    end function put

    subroutine opt_size(v, r)
        !! A width or height: 0 is the default (absent), FORTUI_FILL fills.
        real(c_float), intent(in) :: v
        real, allocatable, intent(out) :: r
        if (v > 0.0 .or. v == UI_FILL) r = v
    end subroutine opt_size

    subroutine opt_gap(v, r)
        real(c_float), intent(in) :: v
        real, allocatable, intent(out) :: r
        if (v >= 0.0) r = v
    end subroutine opt_gap

    subroutine opt_key(v, k)
        integer(c_int32_t), intent(in) :: v
        integer, allocatable, intent(out) :: k
        if (v /= NO_KEY) k = int(v)
    end subroutine opt_key

    subroutine opt_ints(p, n, a)
        !! The `n` integers at `p`, allocated only for a non-null `p`.
        type(c_ptr), intent(in) :: p
        integer(c_int), intent(in) :: n
        integer, allocatable, intent(out) :: a(:)
        integer(c_int), pointer :: v(:)
        if (.not. c_associated(p) .or. n < 1) return
        call c_f_pointer(p, v, [n])
        a = int(v)
    end subroutine opt_ints

    integer(c_int) function flag(x)
        logical, intent(in) :: x
        flag = merge(1_c_int, 0_c_int, x)
    end function flag

    ! --- lifecycle --------------------------------------------------------------------

    integer(c_int) function fortui_abi_version() bind(C, name="fortui_abi_version")
        fortui_abi_version = ABI_VERSION
    end function fortui_abi_version

    integer(c_int) function fortui_init(backend, width, height, title, theme) &
            bind(C, name="fortui_init")
        !! 0 when the backend started; else the backend was unavailable.
        type(c_ptr), value :: backend, title, theme
        integer(c_int), value :: width, height
        character(len=:), allocatable :: name, th
        integer :: stat

        name = str(backend)
        if (len(name) == 0) name = "auto"
        call opt_str(theme, th)
        call ui_init_named(name, int(width), int(height), str(title), stat=stat, theme=th)
        fortui_init = int(stat, c_int)
    end function fortui_init

    subroutine fortui_shutdown() bind(C, name="fortui_shutdown")
        call ui_shutdown()
    end subroutine fortui_shutdown

    subroutine fortui_frame_begin() bind(C, name="fortui_frame_begin")
        call ui_frame_begin()
    end subroutine fortui_frame_begin

    subroutine fortui_present() bind(C, name="fortui_present")
        call ui_present()
    end subroutine fortui_present

    integer(c_int) function fortui_should_close() bind(C, name="fortui_should_close")
        fortui_should_close = flag(ui_should_close())
    end function fortui_should_close

    subroutine fortui_request_quit() bind(C, name="fortui_request_quit")
        call ui_request_quit()
    end subroutine fortui_request_quit

    subroutine fortui_request_frame() bind(C, name="fortui_request_frame")
        call ui_request_frame()
    end subroutine fortui_request_frame

    subroutine fortui_wake_after(seconds) bind(C, name="fortui_wake_after")
        real(c_double), value :: seconds
        call ui_wake_after(real(seconds))
    end subroutine fortui_wake_after

    function fortui_waker() result(fn) bind(C, name="fortui_waker")
        !! A function any thread may call to wake the event loop, or null.
        type(c_funptr) :: fn
        fn = ui_waker()
    end function fortui_waker

    real(c_double) function fortui_time() bind(C, name="fortui_time")
        fortui_time = ui_time()
    end function fortui_time

    integer(c_int) function fortui_set_theme(name) bind(C, name="fortui_set_theme")
        type(c_ptr), value :: name
        integer :: stat
        call ui_set_theme(str(name), stat)
        fortui_set_theme = int(stat, c_int)
    end function fortui_set_theme

    integer(c_size_t) function fortui_theme_name(buf, cap) bind(C, name="fortui_theme_name")
        type(c_ptr), value :: buf
        integer(c_size_t), value :: cap
        fortui_theme_name = put(ui_theme_name(), buf, cap)
    end function fortui_theme_name

    subroutine fortui_window_size(width, height) bind(C, name="fortui_window_size")
        real(c_float), intent(out) :: width, height
        real :: w, h
        call ui_window_size(w, h)
        width = w
        height = h
    end subroutine fortui_window_size

    subroutine fortui_available(width, height) bind(C, name="fortui_available")
        !! What a filling widget composed next would get.
        real(c_float), intent(out) :: width, height
        real :: w, h
        call ui_available(w, h)
        width = w
        height = h
    end subroutine fortui_available

    subroutine fortui_set_title(title) bind(C, name="fortui_set_title")
        type(c_ptr), value :: title
        call ui_set_title(str(title))
    end subroutine fortui_set_title

    ! --- layout -----------------------------------------------------------------------

    subroutine fortui_row_begin(gap, id, height) bind(C, name="fortui_row_begin")
        real(c_float), value :: gap, height
        type(c_ptr), value :: id
        real, allocatable :: g, h
        character(len=:), allocatable :: s
        call opt_gap(gap, g)
        call opt_size(height, h)
        call opt_str(id, s)
        call row_begin(gap=g, id=s, height=h)
    end subroutine fortui_row_begin

    subroutine fortui_row_end() bind(C, name="fortui_row_end")
        call row_end()
    end subroutine fortui_row_end

    subroutine fortui_column_begin(gap, id) bind(C, name="fortui_column_begin")
        real(c_float), value :: gap
        type(c_ptr), value :: id
        real, allocatable :: g
        character(len=:), allocatable :: s
        call opt_gap(gap, g)
        call opt_str(id, s)
        call column_begin(gap=g, id=s)
    end subroutine fortui_column_begin

    subroutine fortui_column_end() bind(C, name="fortui_column_end")
        call column_end()
    end subroutine fortui_column_end

    subroutine fortui_split_begin(id, first, last, gap) bind(C, name="fortui_split_begin")
        !! `first` and `last` are pane widths; 0 leaves a pane to fill.
        type(c_ptr), value :: id
        real(c_float), value :: first, last, gap
        real, allocatable :: a, b, g
        if (first > 0.0) a = first
        if (last > 0.0) b = last
        call opt_gap(gap, g)
        call split_begin(str(id), first=a, last=b, gap=g)
    end subroutine fortui_split_begin

    subroutine fortui_split_next() bind(C, name="fortui_split_next")
        call split_next()
    end subroutine fortui_split_next

    subroutine fortui_split_end() bind(C, name="fortui_split_end")
        call split_end()
    end subroutine fortui_split_end

    subroutine fortui_scroll_begin(id, height, stick) bind(C, name="fortui_scroll_begin")
        type(c_ptr), value :: id
        real(c_float), value :: height
        integer(c_int), value :: stick
        call scroll_begin(str(id), real(height), stick=stick /= 0)
    end subroutine fortui_scroll_begin

    subroutine fortui_scroll_end() bind(C, name="fortui_scroll_end")
        call scroll_end()
    end subroutine fortui_scroll_end

    subroutine fortui_virtual_list_begin(id, count, row_height, height, first, last, stick) &
            bind(C, name="fortui_virtual_list_begin")
        !! Rows `first` to `last` (1-based) are the ones to compose.
        type(c_ptr), value :: id
        integer(c_int), value :: count, stick
        real(c_float), value :: row_height, height
        integer(c_int), intent(out) :: first, last
        integer :: f, l
        call virtual_list_begin(str(id), int(count), real(row_height), real(height), f, l, &
            stick=stick /= 0)
        first = int(f, c_int)
        last = int(l, c_int)
    end subroutine fortui_virtual_list_begin

    subroutine fortui_virtual_list_end() bind(C, name="fortui_virtual_list_end")
        call virtual_list_end()
    end subroutine fortui_virtual_list_end

    subroutine fortui_modal_begin(id, title, width, height) bind(C, name="fortui_modal_begin")
        type(c_ptr), value :: id, title
        real(c_float), value :: width, height
        real, allocatable :: w, h
        call opt_size(width, w)
        call opt_size(height, h)
        call modal_begin(str(id), str(title), width=w, height=h)
    end subroutine fortui_modal_begin

    subroutine fortui_modal_end() bind(C, name="fortui_modal_end")
        call modal_end()
    end subroutine fortui_modal_end

    subroutine fortui_group_begin(id, title, height) bind(C, name="fortui_group_begin")
        type(c_ptr), value :: id, title
        real(c_float), value :: height
        real, allocatable :: h
        call opt_size(height, h)
        call group_begin(str(id), str(title), height=h)
    end subroutine fortui_group_begin

    subroutine fortui_group_end() bind(C, name="fortui_group_end")
        call group_end()
    end subroutine fortui_group_end

    ! --- widgets ----------------------------------------------------------------------

    subroutine fortui_text(value, style, tone, width, ellipsis, id) bind(C, name="fortui_text")
        !! Static text; an `id` makes it addressable (tests, anchors).
        type(c_ptr), value :: value, id
        integer(c_int), value :: style, tone, ellipsis
        real(c_float), value :: width
        real, allocatable :: w
        character(len=:), allocatable :: s
        call opt_size(width, w)
        call opt_str(id, s)
        call text(str(value), style=int(style), tone=int(tone), width=w, ellipsis=ellipsis /= 0, &
            id=s)
    end subroutine fortui_text

    subroutine fortui_text_runs(value, ends, tones, n, style, width, ellipsis) &
            bind(C, name="fortui_text_runs")
        !! Text in `n` runs: run k ends at byte ends[k] (1-based, inclusive)
        !! and has tone tones[k].
        type(c_ptr), value :: value
        integer(c_int), intent(in) :: ends(*), tones(*)
        integer(c_int), value :: n, style, ellipsis
        real(c_float), value :: width
        real, allocatable :: w
        call opt_size(width, w)
        call text(str(value), style=int(style), width=w, ellipsis=ellipsis /= 0, &
            ends=int(ends(1:max(n, 0))), tones=int(tones(1:max(n, 0))))
    end subroutine fortui_text_runs

    integer(c_int) function fortui_button(id, label, key, width, enabled, emphasis) &
            bind(C, name="fortui_button")
        !! 1 in the frame in which the button was activated.
        type(c_ptr), value :: id, label
        integer(c_int32_t), value :: key
        real(c_float), value :: width
        integer(c_int), value :: enabled, emphasis
        integer, allocatable :: k
        real, allocatable :: w
        character(len=:), allocatable :: l
        call opt_key(key, k)
        call opt_size(width, w)
        call opt_str(label, l)
        fortui_button = flag(button(str(id), l, key=k, width=w, enabled=enabled /= 0, &
            emphasis=int(emphasis)))
    end function fortui_button

    integer(c_int) function fortui_checkbox(id, checked, label, key) bind(C, name="fortui_checkbox")
        type(c_ptr), value :: id, label
        integer(c_int), intent(inout) :: checked
        integer(c_int32_t), value :: key
        integer, allocatable :: k
        character(len=:), allocatable :: l
        logical :: c
        call opt_key(key, k)
        call opt_str(label, l)
        c = checked /= 0
        fortui_checkbox = flag(checkbox(str(id), c, l, key=k))
        checked = flag(c)
    end function fortui_checkbox

    integer(c_int) function fortui_slider_int(id, lo, hi, value, step, key, width) &
            bind(C, name="fortui_slider_int")
        type(c_ptr), value :: id
        integer(c_int), value :: lo, hi, step
        integer(c_int), intent(inout) :: value
        integer(c_int32_t), value :: key
        real(c_float), value :: width
        integer, allocatable :: k, s
        real, allocatable :: w
        integer :: v
        call opt_key(key, k)
        call opt_size(width, w)
        if (step > 0) s = int(step)
        v = int(value)
        fortui_slider_int = flag(slider(str(id), int(lo), int(hi), v, step=s, key=k, width=w))
        value = int(v, c_int)
    end function fortui_slider_int

    integer(c_int) function fortui_slider_real(id, lo, hi, value, step, key, width) &
            bind(C, name="fortui_slider_real")
        type(c_ptr), value :: id
        real(c_float), value :: lo, hi, step
        real(c_float), intent(inout) :: value
        integer(c_int32_t), value :: key
        real(c_float), value :: width
        integer, allocatable :: k
        real, allocatable :: w, s
        real :: v
        call opt_key(key, k)
        call opt_size(width, w)
        if (step > 0.0) s = step
        v = value
        fortui_slider_real = flag(slider(str(id), real(lo), real(hi), v, step=s, key=k, width=w))
        value = v
    end function fortui_slider_real

    integer(c_int) function fortui_tabs(id, labels, n, selected) bind(C, name="fortui_tabs")
        type(c_ptr), value :: id, labels
        integer(c_int), value :: n
        integer(c_int), intent(inout) :: selected
        character(len=:), allocatable :: a(:)
        integer :: s
        call str_array(labels, n, a)
        s = int(selected)
        fortui_tabs = flag(tabs(str(id), a, s))
        selected = int(s, c_int)
    end function fortui_tabs

    integer(c_int) function fortui_list_box(id, items, n, selected, width, height, tones, lead, &
            lead_tones, style) bind(C, name="fortui_list_box")
        !! FORTUI_CHANGED when the selection moved, FORTUI_SUBMITTED when an
        !! item was activated (Enter, double click). `tones`, `lead` and
        !! `lead_tones` are arrays of `n` or null, as in list_box.
        type(c_ptr), value :: id, items, tones, lead, lead_tones
        integer(c_int), value :: n, style
        integer(c_int), intent(inout) :: selected
        real(c_float), value :: width, height
        character(len=:), allocatable :: a(:)
        real, allocatable :: w, h
        integer, allocatable :: t(:), l(:), lt(:), st
        logical :: activated
        integer :: s
        call str_array(items, n, a)
        call opt_size(width, w)
        call opt_size(height, h)
        call opt_ints(tones, n, t)
        call opt_ints(lead, n, l)
        call opt_ints(lead_tones, n, lt)
        if (style > 0) st = int(style)
        s = int(selected)
        fortui_list_box = flag(list_box(str(id), a, s, activated, width=w, height=h, tones=t, &
            lead=l, lead_tones=lt, style=st))
        if (activated) fortui_list_box = ior(fortui_list_box, RESULT_SUBMITTED)
        selected = int(s, c_int)
    end function fortui_list_box

    integer(c_int) function fortui_text_input(id, buf, cap, placeholder, width, enabled, lines) &
            bind(C, name="fortui_text_input")
        !! A text field editing the NUL-terminated `buf` of `cap` bytes; an edit
        !! that does not fit is cut at a character boundary. FORTUI_CHANGED and
        !! FORTUI_SUBMITTED (Enter in a single-line field).
        type(c_ptr), value :: id, buf, placeholder
        integer(c_size_t), value :: cap
        real(c_float), value :: width
        integer(c_int), value :: enabled, lines
        character(len=:), allocatable :: value, ph
        real, allocatable :: w
        integer, allocatable :: nl
        logical :: submitted
        integer(c_size_t) :: n
        call opt_str(placeholder, ph)
        call opt_size(width, w)
        if (lines > 1) nl = int(lines)
        value = str(buf)
        fortui_text_input = flag(text_input(str(id), value, placeholder=ph, &
            submitted=submitted, width=w, enabled=enabled /= 0, lines=nl))
        if (submitted) fortui_text_input = ior(fortui_text_input, RESULT_SUBMITTED)
        if (iand(fortui_text_input, RESULT_CHANGED) /= 0) n = put(value, buf, cap)
    end function fortui_text_input

    subroutine fortui_scroll_text(id, value, width, height) bind(C, name="fortui_scroll_text")
        type(c_ptr), value :: id, value
        real(c_float), value :: width, height
        real, allocatable :: w, h
        call opt_size(width, w)
        call opt_size(height, h)
        call scroll_text(str(id), str(value), width=w, height=h)
    end subroutine fortui_scroll_text

    integer(c_int) function fortui_tree_view(id, labels, levels, open, n, selected, height) &
            bind(C, name="fortui_tree_view")
        !! `levels[k]` is the depth of item k (1 at the top); `open[k]` nonzero
        !! when it shows its children. 1 when the selection changed.
        type(c_ptr), value :: id, labels
        integer(c_int), intent(in) :: levels(*)
        integer(c_int), intent(inout) :: open(*)
        integer(c_int), value :: n
        integer(c_int), intent(inout) :: selected
        real(c_float), value :: height
        character(len=:), allocatable :: a(:)
        logical, allocatable :: o(:)
        real, allocatable :: h
        integer :: s, m
        m = max(int(n), 0)
        call str_array(labels, n, a)
        call opt_size(height, h)
        o = open(1:m) /= 0
        s = int(selected)
        fortui_tree_view = flag(tree_view(str(id), a, int(levels(1:m)), o, s, height=h))
        open(1:m) = merge(1_c_int, 0_c_int, o)
        selected = int(s, c_int)
    end function fortui_tree_view

    integer(c_int) function fortui_menu(id, label, items, n) bind(C, name="fortui_menu")
        !! The item chosen in this frame (1-based), else 0; an item "-" separates.
        type(c_ptr), value :: id, label, items
        integer(c_int), value :: n
        character(len=:), allocatable :: a(:)
        call str_array(items, n, a)
        fortui_menu = int(menu(str(id), str(label), a), c_int)
    end function fortui_menu

    integer(c_int) function fortui_dropdown(id, options, n, selected, width) &
            bind(C, name="fortui_dropdown")
        type(c_ptr), value :: id, options
        integer(c_int), value :: n
        integer(c_int), intent(inout) :: selected
        real(c_float), value :: width
        character(len=:), allocatable :: a(:)
        real, allocatable :: w
        integer :: s
        call str_array(options, n, a)
        call opt_size(width, w)
        s = int(selected)
        fortui_dropdown = flag(dropdown(str(id), a, s, width=w))
        selected = int(s, c_int)
    end function fortui_dropdown

    subroutine fortui_badge(label, tone) bind(C, name="fortui_badge")
        type(c_ptr), value :: label
        integer(c_int), value :: tone
        call badge(str(label), tone=int(tone))
    end subroutine fortui_badge

    subroutine fortui_toast(message, tone, seconds) bind(C, name="fortui_toast")
        !! `seconds` of 0 or less is the default duration.
        type(c_ptr), value :: message
        integer(c_int), value :: tone
        real(c_float), value :: seconds
        real, allocatable :: s
        if (seconds > 0.0) s = seconds
        call toast(str(message), tone=int(tone), seconds=s)
    end subroutine fortui_toast

    ! --- keyboard, focus, clipboard ---------------------------------------------------

    integer(c_int) function fortui_key_pressed(key) bind(C, name="fortui_key_pressed")
        integer(c_int), value :: key
        fortui_key_pressed = flag(ui_key_pressed(int(key)))
    end function fortui_key_pressed

    integer(c_int) function fortui_shortcut(chord, label, repeat) bind(C, name="fortui_shortcut")
        !! 1 in the frame in which `chord` ("j", "ctrl+k", "g g") was pressed,
        !! with `repeat` also for each repeat of a held key; `label` names the
        !! action for help and menus.
        type(c_ptr), value :: chord, label
        integer(c_int), value :: repeat
        character(len=:), allocatable :: l
        call opt_str(label, l)
        fortui_shortcut = flag(ui_shortcut(str(chord), repeat=repeat /= 0, label=l))
    end function fortui_shortcut

    subroutine fortui_focus(id, key) bind(C, name="fortui_focus")
        type(c_ptr), value :: id
        integer(c_int32_t), value :: key
        integer, allocatable :: k
        call opt_key(key, k)
        call ui_focus(str(id), key=k)
    end subroutine fortui_focus

    integer(c_int) function fortui_has_focus(id, key) bind(C, name="fortui_has_focus")
        type(c_ptr), value :: id
        integer(c_int32_t), value :: key
        integer, allocatable :: k
        call opt_key(key, k)
        fortui_has_focus = flag(ui_has_focus(str(id), key=k))
    end function fortui_has_focus

    subroutine fortui_reveal(id, key) bind(C, name="fortui_reveal")
        type(c_ptr), value :: id
        integer(c_int32_t), value :: key
        integer, allocatable :: k
        call opt_key(key, k)
        call ui_reveal(str(id), key=k)
    end subroutine fortui_reveal

    subroutine fortui_clipboard_set(value) bind(C, name="fortui_clipboard_set")
        type(c_ptr), value :: value
        call ui_clipboard_set(str(value))
    end subroutine fortui_clipboard_set

    integer(c_size_t) function fortui_clipboard_text(buf, cap) bind(C, name="fortui_clipboard_text")
        type(c_ptr), value :: buf
        integer(c_size_t), value :: cap
        fortui_clipboard_text = put(ui_clipboard_text(), buf, cap)
    end function fortui_clipboard_text

    integer(c_int) function fortui_run_external(args, n, cwd) bind(C, name="fortui_run_external")
        !! Run the `n` arguments `args` on the terminal and wait (an editor);
        !! a terminal backend hands the terminal over meanwhile. The exit code;
        !! 127 when the program could not start.
        type(c_ptr), value :: args, cwd
        integer(c_int), value :: n
        character(len=:), allocatable :: a(:), dir
        integer :: code
        call str_array(args, n, a)
        call opt_str(cwd, dir)
        call ui_run_external(a, code, cwd=dir)
        fortui_run_external = int(code, c_int)
    end function fortui_run_external

    ! --- testing (headless) -----------------------------------------------------------

    subroutine fortui_test_key(key) bind(C, name="fortui_test_key")
        integer(c_int), value :: key
        call ui_inject_key(int(key))
    end subroutine fortui_test_key

    subroutine fortui_test_press(key, code, mods) bind(C, name="fortui_test_press")
        !! A key press with modifiers: `key` a FORTUI_KEY_* or 0 with the
        !! Unicode `code` of a character key; FORTUI_PRESS_REPEAT in `mods`
        !! makes it a repeat of a held key.
        integer(c_int), value :: key, code, mods
        call ui_inject_press(int(key), int(code), iand(int(mods), not(PRESS_REPEAT)), &
            repeat=iand(int(mods), PRESS_REPEAT) /= 0)
    end subroutine fortui_test_press

    subroutine fortui_test_text(utf8) bind(C, name="fortui_test_text")
        type(c_ptr), value :: utf8
        call ui_inject_text(str(utf8))
    end subroutine fortui_test_text

    subroutine fortui_test_pointer(x, y, down) bind(C, name="fortui_test_pointer")
        real(c_float), value :: x, y
        integer(c_int), value :: down
        call ui_inject_pointer(real(x), real(y), down /= 0)
    end subroutine fortui_test_pointer

    subroutine fortui_test_wheel(steps) bind(C, name="fortui_test_wheel")
        real(c_float), value :: steps
        call ui_inject_wheel(real(steps))
    end subroutine fortui_test_wheel

    integer(c_int) function fortui_test_rect(id, x, y, width, height) bind(C, name="fortui_test_rect")
        !! 1 when the node `id` (its full scoped id) was in the last frame.
        type(c_ptr), value :: id
        real(c_float), intent(out) :: x, y, width, height
        real :: a, b, c, d
        fortui_test_rect = flag(ui_node_rect(str(id), a, b, c, d))
        x = a
        y = b
        width = c
        height = d
    end function fortui_test_rect

    integer(c_size_t) function fortui_test_text_of(id, buf, cap) bind(C, name="fortui_test_text_of")
        type(c_ptr), value :: id, buf
        integer(c_size_t), value :: cap
        fortui_test_text_of = put(ui_node_text(str(id)), buf, cap)
    end function fortui_test_text_of

    integer(c_size_t) function fortui_test_focused(buf, cap) bind(C, name="fortui_test_focused")
        type(c_ptr), value :: buf
        integer(c_size_t), value :: cap
        fortui_test_focused = put(ui_focused_id(), buf, cap)
    end function fortui_test_focused

end module fortui_capi
