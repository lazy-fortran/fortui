program test_keyboard
    !! The keyboard alone, headless: Tab and Shift+Tab around the controls, the
    !! focus scrolled into view, tab bars, dialogs that keep the keyboard, and
    !! what lies under the pointer: nothing behind a dialog or a list is hovered.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_node_rect, ui_focused_id
    implicit none
    integer :: stat, tab = 1, volume = 0, pick = 1, k, pressed = 0, failures = 0
    logical :: asks = .false., marks(9) = .false.
    character(len=12) :: wanted = ""
    real :: x, y, w, h, top

    call ui_init(headless_backend_t(), 400, 500, "keyboard", stat=stat)
    call frames(2)
    call order()
    call into_view()
    call tab_bar()
    call dialog()
    call thumb()
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "keyboard: all checks passed"

contains

    subroutine order()
        call ui_inject_key(KEY_TAB)
        call ui_inject_key(KEY_TAB)
        call frames(1)
        call check(ui_focused_id() == "second", "Tab twice before a frame moves twice: " // ui_focused_id())
        call ui_inject_key(KEY_TAB, MOD_SHIFT)
        call frames(1)
        call check(ui_focused_id() == "first", "Shift+Tab goes back: " // ui_focused_id())
        call ui_inject_key(KEY_TAB, MOD_SHIFT)
        call frames(1)
        call check(ui_focused_id() == "pick", "and around the start: " // ui_focused_id())
    end subroutine order

    subroutine into_view()
        wanted = "last"
        call frames(3)
        call check(shows("view/mark#9"), "the last line shows with the focus after it")
        call check(ui_node_rect("view/last", x, y, w, h), "it is composed")
        call check(y + h <= top + 100.0 .and. y >= top, "a control that gets the focus is scrolled into view")
        do k = 1, 8
            call ui_inject_key(KEY_TAB, MOD_SHIFT)
        end do
        call frames(2)
        call check(ui_focused_id() == "view/mark#2" .and. shows("view/mark#2"), &
            "also upwards: " // ui_focused_id())
    end subroutine into_view

    subroutine tab_bar()
        wanted = "bar#1"
        call frames(1)
        call ui_inject_key(KEY_ARROW_RIGHT)
        call frames(1)
        call check(tab == 2 .and. ui_focused_id() == "bar#2", "the focus goes with the tab: " // ui_focused_id())
        call ui_inject_key(KEY_END)
        call frames(1)
        call check(tab == 3 .and. ui_focused_id() == "bar#3", "End goes to the last tab: " // ui_focused_id())
    end subroutine tab_bar

    subroutine dialog()
        wanted = "first"
        call frames(1)
        call point_at("first")
        call check(hovers("first"), "the pointer is over the button")
        asks = .true.
        call frames(2)
        call check(.not. hovers("first"), "nothing behind a dialog is hovered")
        pressed = 0
        call ui_inject_key(KEY_ENTER)
        call frames(1)
        call check(pressed == 0, "Enter does not press what lies behind the dialog")
        do k = 1, 3
            call ui_inject_key(KEY_TAB)
            call frames(1)
            call check(index(ui_focused_id(), "ask/") == 1, "Tab stays in the dialog: " // ui_focused_id())
        end do
        asks = .false.
        call frames(3)
        call check(ui_focused_id() == "first", "the focus comes back behind it: " // ui_focused_id())
    end subroutine dialog

    subroutine thumb()
        !! Pressing the thumb where it stands does not move it.
        volume = 100
        call frames(1)
        call check(ui_node_rect("volume", x, y, w, h), "the slider shows")
        call ui_inject_pointer(x + w - 5.0, y + 0.5 * h, .true.)
        call frames(1)
        call check(volume == 100, "at the end: " // ui_str(volume))
        call ui_inject_pointer(x + w - 5.0, y + 0.5 * h, .false.)
        call frames(1)
        call ui_inject_pointer(x + 5.0, y + 0.5 * h, .true.)
        call frames(1)
        call check(volume == 0, "the start is where the thumb stands at 0: " // ui_str(volume))
        call ui_inject_pointer(x + 5.0, y + 0.5 * h, .false.)
        call frames(1)
    end subroutine thumb

    subroutine frames(n)
        integer, intent(in) :: n
        integer :: i
        do i = 1, n
            call frame()
        end do
    end subroutine frames

    subroutine frame()
        integer :: i
        call ui_frame_begin()
        if (button("first", "First")) pressed = pressed + 1
        if (button("second", "Second")) continue
        if (tabs("bar", [character(5) :: "One", "Two", "Three"], tab)) continue
        if (slider("volume", 0, 100, volume, width=200.0)) continue
        call scroll_begin("view", 100.0)
        do i = 1, size(marks)
            if (checkbox("mark", marks(i), "Mark", key=i)) continue
        end do
        if (button("last", "Last")) continue
        call scroll_end()
        if (dropdown("pick", [character(5) :: "One", "Two"], pick)) continue
        if (asks) then
            call modal_begin("ask", "Sure?")
            if (button("yes", "Yes")) continue
            if (button("no", "No")) continue
            call modal_end()
        end if
        if (wanted /= "") call ui_focus(trim(wanted))
        wanted = ""
        call ui_present()
    end subroutine frame

    subroutine point_at(id)
        character(*), intent(in) :: id
        call check(ui_node_rect(id, x, y, w, h), "the control shows")
        call ui_inject_pointer(x + 0.5 * w, y + 0.5 * h, .false.)
        call frames(2)
    end subroutine point_at

    logical function hovers(id)
        character(*), intent(in) :: id
        type(fortui_context_t), pointer :: ctx
        ctx => get_default_context()
        hovers = ctx%previous_frame%nodes(ctx%previous_frame%find(id))%hovered
    end function hovers

    logical function shows(id)
        !! Wholly within the 100 units of the scroll container.
        character(*), intent(in) :: id
        real :: below, a(4)
        shows = ui_node_rect("volume", a(1), a(2), a(3), a(4))
        top = a(2) + a(4) + theme_gap()
        shows = ui_node_rect(id, a(1), below, a(3), a(4))
        shows = shows .and. below >= top - 0.5 .and. below + a(4) <= top + 100.5
    end function shows

    real function theme_gap()
        !! What the page keeps between two controls.
        real :: a(4), b(4)
        logical :: found
        found = ui_node_rect("first", a(1), a(2), a(3), a(4))
        found = ui_node_rect("second", b(1), b(2), b(3), b(4))
        theme_gap = b(2) - a(2) - a(4)
    end function theme_gap

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_keyboard
