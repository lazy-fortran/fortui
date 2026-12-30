program test_field_view
    !! What a text field shows and hides, headless: texts larger than the field
    !! scroll with the caret, and a click counts from what is shown; steps by
    !! words; a double click; a secret field, whose text leaves it only by its
    !! value. A character is 10 wide here, a line 25 high, the padding 6.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_html, only: ui_frame_html
    use fortui_input, only: KEY_NONE, input_set_time
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_inject_text, ui_inject_press, &
        ui_inject_wheel, ui_inject_time, ui_node_rect, ui_node_text, ui_node_scroll
    implicit none
    character(*), parameter :: NL = new_line('a'), BULLET = char(226) // char(128) // char(162)
    character(len=:), allocatable :: line, area, key
    character(len=4) :: focus = ""
    integer :: stat, failures = 0
    double precision :: clock = 0d0

    line = "0123456789abcdefghij"
    area = "one" // NL // "two" // NL // "three" // NL // "four" // NL // "five"
    key = "s" // char(195) // char(182) // "cret word"
    call ui_init(headless_backend_t(), 400, 400, "field", stat=stat)
    call frame()
    call long_line()
    call long_area()
    call words()
    call secrets()
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "field view: all checks passed"

contains

    subroutine long_line()
        !! Ten characters fit. With the caret at the end, the last ten show.
        call focus_on("line")
        call ui_inject_key(KEY_END)
        call frame()
        call click("line", 6.0 + 21.0, 10.0)
        call typed("|")
        call check(line == "0123456789ab|cdefghij", "a click counts from the characters shown: " // line)
        call ui_inject_key(KEY_HOME)
        call frame()
        call click("line", 6.0 + 21.0, 10.0)
        call typed("|")
        call check(line == "01|23456789ab|cdefghij", "Home shows the start again: " // line)
        call focus_on("area")
        call click("line", 6.0 + 11.0, 10.0)
        call typed("|")
        call check(line == "0|1|23456789ab|cdefghij", "a field left shows its start: " // line)
    end subroutine long_line

    subroutine long_area()
        !! Three lines fit of five.
        call check(abs(top_of("area")) < 0.1, "the area shows its first line")
        call focus_on("area")
        call ui_inject_press(KEY_NONE, iachar("a"), MOD_CTRL)
        call frame()
        call ui_inject_key(KEY_ARROW_DOWN)
        call frame()
        call check(abs(top_of("area") - 50.0) < 0.1, "the last lines show with the caret in them")
        call click("area", 6.0 + 11.0, 6.0 + 5.0)
        call typed("|")
        call check(index(area, "t|hree") > 0, "a click counts from the line shown first: " // area)
        call ui_inject_wheel(1.0)
        call frame()
        call check(abs(top_of("area")) < 0.1, "the wheel scrolls without moving the caret")
        call typed("|")
        call check(index(area, "t||hree") > 0 .and. abs(top_of("area")) < 0.1, &
            "typing goes on at the caret: " // area)
    end subroutine long_area

    subroutine words()
        line = "alpha beta"
        call focus_on("line")
        call ui_inject_key(KEY_END)
        call frame()
        call with_ctrl(KEY_ARROW_LEFT)
        call typed("|")
        call check(line == "alpha |beta", "Ctrl with Left goes to the start of the word: " // line)
        call with_ctrl(KEY_BACKSPACE)
        call check(line == "beta", "Ctrl with Backspace removes the word before: " // line)
        line = "alpha beta gamma"
        call ui_inject_key(KEY_HOME)
        call frame()
        call with_ctrl(KEY_ARROW_RIGHT)
        call with_ctrl(KEY_DELETE)
        call check(line == "alpha gamma", "Ctrl with Right and Delete go to the end of the word: " // line)
        call focus_on("line")
        call ui_inject_key(KEY_HOME)
        call frame()
        call click("line", 6.0 + 83.0, 10.0)
        call click("line", 6.0 + 83.0, 10.0, again=.true.)
        call typed("delta")
        call check(line == "alpha delta", "a double click selects the word: " // line)
    end subroutine words

    subroutine secrets()
        character(len=:), allocatable :: html
        call focus_on("key")
        call check(ui_node_text("key") == repeat(BULLET, 11), "a bullet for each character: " // ui_node_text("key"))
        html = ui_frame_html()
        call check(index(html, 'type="password"') > 0 .and. index(html, "cret") == 0, "no secret in the page")
        call check(index(html, 'aria-label="Key for the server"') > 0, "the field has a name")
        call ui_clipboard_set("before")
        call ui_inject_press(KEY_NONE, iachar("a"), MOD_CTRL)
        call ui_inject_press(KEY_NONE, iachar("c"), MOD_CTRL)
        call ui_inject_press(KEY_NONE, iachar("x"), MOD_CTRL)
        call frame()
        call check(ui_clipboard_text() == "before", "a secret is not copied")
        call check(len(key) == 12, "nor cut")
        call click("key", 6.0 + 31.0, 10.0)
        call typed("|")
        call check(key == "s" // char(195) // char(182) // "c|ret word", "a click counts characters: " // key)
        call click("key", 6.0 + 31.0, 10.0)
        call with_ctrl(KEY_ARROW_LEFT)
        call typed("|")
        call check(key(1:1) == "|", "steps by words do not show where they begin: " // key)
        call ui_inject_press(KEY_NONE, iachar("a"), MOD_CTRL)
        call ui_inject_press(KEY_NONE, iachar("v"), MOD_CTRL)
        call frame()
        call check(key == "before", "a key can be pasted: " // key)
    end subroutine secrets

    real function top_of(id)
        character(*), intent(in) :: id
        real :: height; integer :: n
        if (.not. ui_node_scroll(id, top_of, height, n)) top_of = -1.0
    end function top_of

    subroutine frame()
        call ui_frame_begin()
        if (text_input("line", line, width=112.0)) continue
        if (text_input("area", area, lines=3, width=200.0)) continue
        if (text_input("key", key, width=200.0, secret=.true., label="Key for the server")) continue
        if (focus /= "") call ui_focus(trim(focus))
        focus = ""
        call ui_present()
    end subroutine frame

    subroutine focus_on(id)
        character(*), intent(in) :: id
        focus = id
        call frame()
        call frame()
    end subroutine focus_on

    subroutine typed(text)
        character(*), intent(in) :: text
        call ui_inject_text(text)
        call frame()
    end subroutine typed

    subroutine with_ctrl(named)
        integer, intent(in) :: named
        call ui_inject_press(named, 0, MOD_CTRL)
        call ui_inject_key(named)
        call frame()
    end subroutine with_ctrl

    subroutine click(id, dx, dy, again)
        character(*), intent(in) :: id
        real, intent(in) :: dx, dy
        logical, intent(in), optional :: again       ! at once, a double click
        real :: x, y, w, h
        clock = clock + 1d0
        if (present(again)) clock = clock - 0.9d0
        call ui_inject_time(clock)
        call check(ui_node_rect(id, x, y, w, h), "the field shows")
        call ui_inject_pointer(x + dx, y + dy, .true.)
        call frame()
        call ui_inject_pointer(x + dx, y + dy, .false.)
        call frame()
    end subroutine click

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_field_view
