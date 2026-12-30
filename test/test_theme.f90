program test_theme
    !! Themes: names, the user's choice from FORTUI_THEME or the config file, theme
    !! metrics in composition, and the painters. The classic button is checked
    !! pixel by pixel against Windows 95 (colours measured in a Windows 95
    !! screenshot: white and black outside, #DFDFDF and #808080 inside, black frame
    !! on the default button), rasterizing the display list in this test.
    use iso_c_binding
    use iso_fortran_env, only: int32
    use fortui_theme, only: ui_theme_t, theme, theme_named, theme_select, theme_requested, &
        theme_set, theme_macos, &
        theme_refresh, theme_follows_desktop, theme_told, theme_rgb, STYLE_CLASSIC, STYLE_FLUENT, STYLE_NATIVE
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_BUTTON, UI_CHECKBOX, UI_EMPHASIS_PRIMARY, &
        ui_control_height, UI_LIST_BOX, UI_TONE_NORMAL, UI_TONE_NEGATIVE, UI_TONE_ACCENT, &
        UI_SLIDER, UI_TAB, UI_SELECT, UI_LINK, UI_MENU_ITEM
    use fortui_paint, only: paint_list_t, paint_frame, PAINT_RECT, PAINT_TEXT, PATTERN_CHECKER
    implicit none

    interface
        integer(c_int) function setenv(name, value, overwrite) &
#ifdef _WIN32
                bind(C, name="fortui_test_setenv")
#else
            bind(C, name="setenv")
#endif
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*), value(*)
            integer(c_int), value :: overwrite
        end function
        integer(c_int) function unsetenv(name) &
#ifdef _WIN32
                bind(C, name="fortui_test_unsetenv")
#else
            bind(C, name="unsetenv")
#endif
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*)
        end function
    end interface

    integer :: failures = 0

    call test_auto()
    call test_names()
    call test_requested()
    call test_classic_button()
    call test_classic_checkbox()
    call test_fluent_button()
    call test_list_tones("classic")
    call test_list_tones("fluent-dark")
    call test_native_controls()
#ifdef __APPLE__
    call test_macos_appearances()
#endif

    if (failures > 0) then
        print '(i0,a)', failures, " theme checks failed"
        error stop 1
    end if
    print '(a)', " fortui theme tests passed"

contains

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            failures = failures + 1
            print '(a)', "FAIL: " // what
        end if
    end subroutine check

    subroutine test_auto()
        logical :: ok, changed
        call theme_select("fluent", ok)
        call check(ok .and. theme_follows_desktop(), "Fluent follows desktop appearance")
        changed = theme_refresh(1)
        call check(theme%dark, "desktop dark preference")
        changed = theme_refresh(2)
        call check(changed .and. .not. theme%dark, "scheduled desktop switch to light")
        call theme_select("fluent-dark", ok)
        changed = theme_refresh(2)
        call check(.not. changed .and. theme%dark, "explicit dark overrides desktop")
        call theme_select("fluent-light", ok)
        changed = theme_refresh(1)
        call check(.not. changed .and. .not. theme%dark, "explicit light overrides desktop")
        call theme_select("classic", ok)
        changed = theme_refresh(1)
        call check(.not. changed .and. theme%kind == STYLE_CLASSIC, "classic stays classic")
        call check(.not. theme_told("fluent-dark") .and. theme%kind == STYLE_CLASSIC, "also inside fortdesk")
        call theme_select("fluent", ok)
        call check(theme_told("classic") .and. theme%kind == STYLE_CLASSIC, "the look of fortdesk")
        changed = theme_refresh(1)
        call check(.not. changed .and. theme%kind == STYLE_CLASSIC, "which counts more than the system's preference")
        call check(theme_told("fluent-dark") .and. theme%dark, "and its next one")
    end subroutine

    subroutine test_names()
        type(ui_theme_t) :: t
        logical :: ok
        call theme_named("Classic", t, ok)
        call check(ok .and. t%kind == STYLE_CLASSIC .and. t%control_height == 23.0, &
            "classic: 23 px buttons")
        call theme_named("fluent-dark", t, ok)
        call check(ok .and. t%kind == STYLE_FLUENT .and. t%dark, "fluent-dark")
        call theme_named("material", t, ok)
        call check(.not. ok, "material is gone")
        call theme_named("no-such-theme", t, ok)
        call check(.not. ok, "unknown names are refused")
        call check(theme_rgb(int(z'C0C0C0')) == int(z'FFC0C0C0', int32), &
            "packed like ui_rgba (R in the low byte)")
    end subroutine test_names

    subroutine test_requested()
        !! FORTUI_THEME wins over `theme =` in $XDG_CONFIG_HOME/fortui/config,
        !! which wins over the application's default.
        character(len=512) :: dir
        integer :: u, rc
        dir = "build/test-theme-config"
#ifdef _WIN32
        call execute_command_line('if not exist "build\test-theme-config\fortui" ' // &
            'mkdir "build\test-theme-config\fortui"')
#else
        call execute_command_line("mkdir -p " // trim(dir) // "/fortui")
#endif
        open (newunit=u, file=trim(dir) // "/fortui/config", status="replace", action="write")
        write (u, '(a)') "# FortUI settings"
        write (u, '(a)') "theme = classic"
        close (u)
        rc = setenv("XDG_CONFIG_HOME" // c_null_char, trim(dir) // c_null_char, 1_c_int)
        rc = unsetenv("FORTUI_THEME" // c_null_char)
        call check(theme_requested("fluent") == "classic", "config file theme")
        rc = setenv("FORTUI_THEME" // c_null_char, "fluent-dark" // c_null_char, 1_c_int)
        call check(theme_requested("fluent") == "fluent-dark", "environment wins")
        rc = unsetenv("FORTUI_THEME" // c_null_char)
        rc = setenv("XDG_CONFIG_HOME" // c_null_char, trim(dir) // "/none" // c_null_char, &
            1_c_int)
        call check(theme_requested("fluent") == "fluent", "application default")
    end subroutine test_requested

    subroutine test_list_tones(name)
        !! A focused list with a toned lead on the selected row and an accent
        !! lead on the next: the selected row is one colour, the accent is the
        !! theme's accent text (Classic's fill accent is the grey button face).
        character(*), intent(in) :: name
        type(ui_node_t) :: node
        type(paint_list_t) :: list
        logical :: ok, saw_negative, saw_accent
        integer :: k
        call theme_select(name, ok)
        node%kind = UI_LIST_BOX
        node%width = 200.0
        node%height = 60.0
        node%focused = .true.
        node%value = 1.0
        node%body = "M a* main"
        node%line_count = 2
        allocate(node%lines(2))
        node%lines(1)%first = 1
        node%lines(1)%last = 3
        node%lines(2)%first = 4
        node%lines(2)%last = 9
        node%lines(2)%y = 16.0
        node%run_end = [1, 3, 5, 9]
        node%run_tone = [UI_TONE_NEGATIVE, UI_TONE_NORMAL, UI_TONE_ACCENT, UI_TONE_NORMAL]
        call paint_one(node, 220, 80, list)
        saw_negative = .false.
        saw_accent = .false.
        do k = 1, list%n
            if (list%cmds(k)%kind /= PAINT_TEXT) cycle
            if (list%cmds(k)%fill == theme%negative) saw_negative = .true.
            if (list%cmds(k)%fill == theme%link) saw_accent = .true.
        end do
        call check(.not. saw_negative, name // ": the selected row is in the selection's ink")
        call check(saw_accent .and. theme%link /= theme%face, &
            name // ": an accent lead is readable accent text")
        if (name == "classic") call check(any(list%cmds(1:list%n)%pattern == PATTERN_CHECKER &
            .and. list%cmds(1:list%n)%fill == theme%on_caption), &
            "classic: the focused list dots its selected item")
    end subroutine test_list_tones

    subroutine test_macos_appearances()
        !! The system's controls in a fixed light or dark appearance.
        type(ui_theme_t) :: t
        logical :: ok
        call theme_named("macos-dark", t, ok)
        call check(ok .and. t%kind == STYLE_NATIVE .and. t%dark, "macos-dark is the dark native look")
        call theme_named("macos-light", t, ok)
        call check(ok .and. t%kind == STYLE_NATIVE .and. .not. t%dark, &
            "macos-light is the light native look")
    end subroutine test_macos_appearances

    subroutine test_native_controls()
        !! With the system's controls (theme macos) the host draws a list, a
        !! slider, tabs, a drop-down, a link and menu commands itself: the
        !! painter leaves them out and paints the window only.
        type(ui_node_t) :: node
        type(paint_list_t) :: list
        integer :: k
        integer, parameter :: hosted(5) = [UI_SLIDER, UI_TAB, UI_SELECT, UI_LINK, UI_MENU_ITEM]
        call theme_set(theme_macos(.false.))
        node%kind = UI_LIST_BOX
        node%width = 200.0
        node%height = 60.0
        node%body = "one"
        node%line_count = 1
        allocate(node%lines(1))
        node%lines(1)%last = 3
        call paint_one(node, 220, 80, list)
        call check(list%n == 1 .and. count(list%cmds(1:list%n)%kind == PAINT_TEXT) == 0, &
            "macos: a list is the host's, the painter paints the window only")
        do k = 1, size(hosted)
            node = ui_node_t()
            node%kind = hosted(k)
            node%width = 120.0
            node%height = 30.0
            node%text = "x"
            call paint_one(node, 220, 80, list)
            call check(list%n == 1, "macos: the host draws a node of kind " // achar(48 + hosted(k) / 10) // &
                achar(48 + mod(hosted(k), 10)))
        end do
    end subroutine test_native_controls

    subroutine paint_one(node, w, h, list)
        type(ui_node_t), intent(in) :: node
        integer, intent(in) :: w, h
        type(paint_list_t), intent(inout) :: list
        type(ui_frame_t) :: frame
        integer :: k
        call frame%reset()
        k = frame%append(node)
        call paint_frame(frame, 1.0, real(w), real(h), list)
    end subroutine paint_one

    function raster(list, w, h) result(px)
        !! Square, solid rectangles and checker patterns of a display list, in
        !! order, onto a w x h canvas (text ignored).
        type(paint_list_t), intent(in) :: list
        integer, intent(in) :: w, h
        integer(int32) :: px(0:w - 1, 0:h - 1)
        integer :: k, x, y
        px = 0
        do k = 1, list%n
            associate(c => list%cmds(k))
                if (c%kind /= PAINT_RECT .or. c%radius > 0.0) cycle
                do y = max(0, nint(c%y)), min(h - 1, nint(c%y + c%h) - 1)
                    do x = max(0, nint(c%x)), min(w - 1, nint(c%x + c%w) - 1)
                        if (c%pattern == PATTERN_CHECKER) then
                            if (modulo(x + y, 2) == 0) then
                                if (c%fill /= 0) px(x, y) = c%fill
                            else
                                if (c%stroke /= 0) px(x, y) = c%stroke
                            end if
                        else if (c%fill /= 0) then
                            px(x, y) = c%fill
                        end if
                    end do
                end do
            end associate
        end do
    end function raster

    subroutine test_classic_button()
        type(ui_node_t) :: node
        type(paint_list_t) :: list
        integer(int32), allocatable :: px(:, :)
        integer(int32) :: white, light, grey, black, face
        logical :: ok

        call theme_select("classic", ok)
        call check(ui_control_height() == 23.0, "classic metrics in composition")
        white = theme_rgb(int(z'FFFFFF'))
        light = theme_rgb(int(z'DFDFDF'))
        grey = theme_rgb(int(z'808080'))
        black = theme_rgb(int(z'000000'))
        face = theme_rgb(int(z'C0C0C0'))
        node%kind = UI_BUTTON
        node%text = "Cancel"
        node%x = 10.0
        node%y = 10.0
        node%width = 75.0
        node%height = 23.0
        call paint_one(node, 100, 40, list)
        allocate(px(0:99, 0:39))
        px = raster(list, 100, 40)
        call check(px(10, 10) == white .and. px(83, 10) == white .and. px(10, 31) == white, &
            "outer top and left edges white")
        call check(px(84, 10) == black .and. px(84, 32) == black .and. px(10, 32) == black, &
            "outer bottom and right edges black, corners included")
        call check(px(11, 11) == light .and. px(82, 11) == light .and. px(11, 30) == light, &
            "inner top and left edges light grey")
        call check(px(83, 11) == grey .and. px(83, 31) == grey .and. px(11, 31) == grey, &
            "inner bottom and right edges grey")
        call check(px(15, 15) == face, "button face")
        call check(count(list%cmds(1:list%n)%kind == PAINT_TEXT) == 1, "one label")

        node%emphasis = UI_EMPHASIS_PRIMARY
        call paint_one(node, 100, 40, list)
        px = raster(list, 100, 40)
        call check(px(10, 10) == black .and. px(84, 32) == black .and. px(11, 11) == white &
            .and. px(83, 31) == black .and. px(12, 12) == light .and. px(82, 30) == grey, &
            "default button: black frame around the bevel")
    end subroutine test_classic_button

    subroutine test_classic_checkbox()
        !! 13 px sunken box: grey/white outside, black/light grey inside, white
        !! inside that, and the check glyph's corner pixels.
        type(ui_node_t) :: node
        type(paint_list_t) :: list
        integer(int32), allocatable :: px(:, :)
        logical :: ok
        call theme_select("classic", ok)
        node%kind = UI_CHECKBOX
        node%text = "Option"
        node%checked = .true.
        node%width = 80.0
        node%height = 13.0
        call paint_one(node, 100, 20, list)
        allocate(px(0:99, 0:19))
        px = raster(list, 100, 20)
        call check(px(0, 0) == theme_rgb(int(z'808080')) .and. &
            px(12, 12) == theme_rgb(int(z'FFFFFF')) .and. &
            px(1, 1) == theme_rgb(int(z'000000')) .and. &
            px(11, 11) == theme_rgb(int(z'DFDFDF')), "sunken check box edge")
        call check(px(2, 2) == theme_rgb(int(z'FFFFFF')), "white inside")
        call check(px(9, 3) == theme_rgb(int(z'000000')) .and. &
            px(3, 3) == theme_rgb(int(z'FFFFFF')) .and. px(3, 5) == theme_rgb(int(z'000000')) &
            .and. px(5, 9) == theme_rgb(int(z'000000')), "check glyph")
    end subroutine test_classic_checkbox

    subroutine test_fluent_button()
        !! Fluent 2: a secondary button is one 4 px rounded white rectangle with a
        !! 1 px #D1D1D1 stroke, a primary one is brand blue #0F6CBD without stroke.
        type(ui_node_t) :: node
        type(paint_list_t) :: list
        logical :: ok
        integer :: k, n
        call theme_select("fluent-light", ok)
        call check(ui_control_height() == 32.0, "fluent metrics in composition")
        node%kind = UI_BUTTON
        node%text = "Save"
        node%width = 100.0
        node%height = 32.0
        call paint_one(node, 120, 50, list)
        n = 0
        do k = 1, list%n
            associate(c => list%cmds(k))
                if (c%kind == PAINT_RECT .and. c%radius == 4.0 .and. c%border == 1.0 .and. &
                    c%fill == theme_rgb(int(z'FFFFFF')) .and. &
                    c%stroke == theme_rgb(int(z'D1D1D1'))) n = n + 1
            end associate
        end do
        call check(n == 1, "secondary: white, 4 px corners, 1 px #D1D1D1 stroke")
        node%emphasis = UI_EMPHASIS_PRIMARY
        call paint_one(node, 120, 50, list)
        n = 0
        do k = 1, list%n
            associate(c => list%cmds(k))
                if (c%kind == PAINT_RECT .and. c%radius == 4.0 .and. c%border == 0.0 .and. &
                    c%fill == theme_rgb(int(z'0F6CBD'))) n = n + 1
            end associate
        end do
        call check(n == 1, "primary: brand blue #0F6CBD")
    end subroutine test_fluent_button

end program test_theme
