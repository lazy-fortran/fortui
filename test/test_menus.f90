program test_menus
    !! Menu bars: opening by pointer, Alt with the access key and F10, moving
    !! between menus by hovering and arrow keys, choosing by click, Enter,
    !! access letter and shortcut, disabled items, closing by Escape and by a
    !! press outside, and keys kept from what is composed after an open menu.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_inject_press, ui_inject_text, &
        ui_node_rect, ui_inject_menu, ui_menu_spec, ui_inject_secondary
    use fortui_input, only: KEY_NONE, KEY_F1
    implicit none
    integer :: fails = 0, stat
    integer :: news = 0, opens = 0, undos = 0, redos = 0, wraps = 0, under = 0, copies = 0, pastes = 0, openings = 0
    logical :: wrap = .false., just = .false.
    character(len=:), allocatable :: typed, spec
    type(headless_backend_t) :: mac
    character, parameter :: tab = achar(9), nl = achar(10)
    real :: x, y, w, h, fx, fy, fw, fh, ex, ey, ew, eh, w1, w2

    typed = ""
    call ui_init(headless_backend_t(), 800, 600, 'menus', stat=stat)
    call frames(2)
    call check(ui_node_rect('menubar/menu#1', fx, fy, fw, fh), 'the File title is in the bar')
    call check(ui_node_rect('menubar/menu#2', ex, ey, ew, eh) .and. ex > fx, &
        'the Edit title follows it')
    call check(.not. ui_node_rect('menubar/menu#1.list/item#1', x, y, w, h), 'menus start closed')

    ! A shortcut chooses its item with the menu closed.
    call ui_inject_press(KEY_NONE, iachar('n'), MOD_CTRL)
    call frames(2)
    call check(news == 1, 'Ctrl+N chooses New with its menu closed')

    ! A press on the title opens the menu below it.
    call click(fx + 5.0, fy + 5.0)
    call check(ui_node_rect('menubar/menu#1.list/item#1', x, y, w, h), 'a click opens File')
    call check(y >= fy + fh - 0.5 .and. abs(x - fx) < 0.5, 'the menu hangs below its title')
    call check(ui_node_rect('menubar/menu#1.list/item#2', x, y, w1, h) .and. &
        ui_node_rect('menubar/menu#1.list/item#3', x, y, w2, h) .and. abs(w1 - w2) < 0.5 .and. &
        w1 > 150.0, 'items share the width of the widest label with its shortcut')

    ! Hovering another title moves the open menu there.
    call ui_inject_pointer(ex + 5.0, ey + 5.0, .false.)
    call frames(2)
    call check(ui_node_rect('menubar/menu#2.list/item#1', x, y, w, h) .and. &
        .not. ui_node_rect('menubar/menu#1.list/item#1', x, y, w, h), 'hovering Edit opens it instead')

    ! A disabled item does nothing; clicking an item chooses it and closes.
    if (.not. ui_node_rect('menubar/menu#2.list/item#1', x, y, w, h)) call check(.false., 'node found')
    call click(x + 10.0, y + 5.0)
    call check(undos == 0, 'a disabled item is not chosen')
    if (.not. ui_node_rect('menubar/menu#2.list/item#2', x, y, w, h)) call check(.false., 'node found')
    call click(x + 10.0, y + 5.0)
    call check(redos == 1, 'a click chooses Redo')
    call check(.not. ui_node_rect('menubar/menu#2.list/item#2', x, y, w, h), 'choosing closes the menu')

    ! F10 opens the first menu, Down highlights the next item, Enter chooses.
    call ui_inject_pointer(700.0, 500.0, .false.)
    call ui_inject_key(KEY_F1 + 9)
    call frames(2)
    call check(ui_node_rect('menubar/menu#1.list/item#1', x, y, w, h), 'F10 opens File')
    call ui_inject_key(KEY_ARROW_DOWN)
    call frames(1)
    call ui_inject_key(KEY_ENTER)
    call frames(2)
    call check(opens == 1, 'Down and Enter choose the second item, Open')
    call ui_inject_key(KEY_F1 + 9)
    call frames(2)
    call ui_inject_key(KEY_ARROW_DOWN)
    call ui_inject_key(KEY_ARROW_UP)
    call ui_inject_key(KEY_ARROW_DOWN)
    call ui_inject_key(KEY_ENTER)
    call frames(2)
    call check(opens == 2, 'as do all keys that come before one frame')
    opens = 1

    ! Arrow keys move between menus; Escape closes; typing does not reach the
    ! field below while a menu is open.
    call ui_inject_key(KEY_F1 + 9)
    call frames(1)
    call ui_inject_key(KEY_ARROW_RIGHT)
    call frames(2)
    call check(ui_node_rect('menubar/menu#2.list/item#1', x, y, w, h), 'Right moves to Edit')
    call ui_inject_text('q')
    call frames(2)
    call check(len(typed) == 0, 'typing goes to the open menu, not the field')
    call ui_inject_key(KEY_ESCAPE)
    call frames(2)
    call check(.not. ui_node_rect('menubar/menu#2.list/item#1', x, y, w, h), 'Escape closes')

    ! Alt and the access key open a menu, the item's letter chooses it.
    call ui_inject_press(KEY_NONE, iachar('v'), MOD_ALT)
    call frames(2)
    call check(ui_node_rect('menubar/menu#3.list/item#1', x, y, w, h), 'Alt+V opens View')
    call ui_inject_text('w')
    call frames(2)
    call check(wraps == 1 .and. wrap, 'W chooses Wrap lines, which then is checked')

    ! A press outside closes the menu and reaches nothing under it.
    call click(fx + 5.0, fy + 5.0)
    if (.not. ui_node_rect('under', x, y, w, h)) call check(.false., 'node found')
    call click(x + 5.0, y + 5.0)
    call check(.not. ui_node_rect('menubar/menu#1.list/item#1', fx, fy, fw, fh), &
        'a press outside closes the menu')
    call check(under == 0, 'and does not press what is under it')
    call click(x + 5.0, y + 5.0)
    call check(under == 1, 'the next press does')

    ! A right click on a control opens its context menu at the pointer.
    if (.not. ui_node_rect('under', x, y, w, h)) call check(.false., 'node found')
    call ui_inject_secondary(x + 40.0, y + 30.0)
    call frames(2)
    call check(ui_node_rect('under-menu.list/item#2', fx, fy, fw, fh), 'a right click opens the context menu')
    call check(openings == 1, 'opened is true in the one frame it opens')
    call check(ui_node_rect('under-menu.list/item#1', fx, fy, fw, fh) .and. abs(fx - x - 40.0) < 0.5 .and. &
        abs(fy - y - 30.0) < 0.5, 'at the pointer')
    if (.not. ui_node_rect('under-menu.list/item#2', fx, fy, fw, fh)) call check(.false., 'node found')
    call click(fx + 10.0, fy + 5.0)
    call check(pastes == 1 .and. under == 1, 'an item is chosen and the control under it is not pressed')
    call check(.not. ui_node_rect('under-menu.list/item#2', fx, fy, fw, fh), 'choosing closes it')
    call ui_inject_secondary(x + 690.0, y + 290.0)
    call frames(2)
    call check(ui_node_rect('under-menu.list/item#1', fx, fy, fw, fh) .and. fx + fw <= 800.5, &
        'near the window edge it opens to the left')
    call ui_inject_key(KEY_ARROW_DOWN)
    call frames(1)
    call ui_inject_key(KEY_ENTER)
    call frames(2)
    call check(copies == 1, 'Down and Enter choose Copy')
    call ui_inject_secondary(x + 40.0, y + 30.0)
    call frames(2)
    call ui_inject_key(KEY_ESCAPE)
    call frames(2)
    call check(.not. ui_node_rect('under-menu.list/item#1', fx, fy, fw, fh), 'Escape closes it')
    call ui_inject_secondary(780.0, 590.0)
    call frames(2)
    call check(.not. ui_node_rect('under-menu.list/item#1', fx, fy, fw, fh), &
        'a right click elsewhere opens nothing')

    call check(ui_shortcut_text('mod+shift+s') == 'Ctrl+Shift+S' .or. &
        ui_shortcut_text('mod+shift+s') == '⇧⌘S', 'shortcuts are written as the platform does')

    call ui_shutdown()

    ! With a system menu bar the menus go there, and its choices come back.
    mac%native_menus = .true.
    call ui_init(mac, 800, 600, 'menus', stat=stat)
    news = 0
    redos = 0
    wrap = .false.
    call frames(2)
    call check(.not. ui_node_rect('menubar/menu#1', fx, fy, fw, fh), 'no menu bar in the window')
    spec = ui_menu_spec()
    call check(index(spec, 'M' // tab // 'File' // nl // 'I' // tab // '1' // tab // '0' // tab // &
        'n' // tab // '8' // tab // 'New' // nl) == 1, 'File and New with Command+N lead the description')
    call check(index(spec, 'I' // tab // '4' // tab // '1' // tab // 'z' // tab // '8' // tab // 'Undo') > 0, &
        'Undo is disabled')
    call check(index(spec, 'I' // tab // '3' // tab // '0' // tab // 's' // tab // '9' // tab // 'Save as...') > 0, &
        'Save as has Shift+Command+S')
    call check(index(spec, nl // 'S' // nl) > 0, 'separators are kept')
    call ui_inject_menu(5)
    call frames(2)
    call check(redos == 1, 'the system bar chooses Redo by its tag')
    call ui_inject_menu(4)
    call frames(2)
    call check(undos == 0, 'a disabled item is not chosen from the system bar')
    call ui_inject_menu(6)
    call frames(2)
    spec = ui_menu_spec()
    call check(wrap .and. index(spec, 'I' // tab // '6' // tab // '2' // tab) > 0, &
        'a chosen check item is checked in the next description')
    call ui_shutdown()
    if (fails > 0) then
        print '(i0,a)', fails, ' menu checks failed'
        error stop 1
    end if
    print '(a)', 'menus: all checks passed'

contains

    subroutine frames(n)
        integer, intent(in) :: n
        integer :: f
        do f = 1, n
            call ui_frame_begin()
            call menu_bar_begin('menubar')
            call menu_begin('&File')
            if (menu_item('&New', shortcut='mod+n', icon='document-new')) news = news + 1
            if (menu_item('&Open...', shortcut='mod+o', icon='document-open')) opens = opens + 1
            call menu_separator()
            if (menu_item('Save &as...', shortcut='mod+shift+s')) continue
            call menu_end()
            call menu_begin('&Edit')
            if (menu_item('&Undo', shortcut='mod+z', enabled=.false.)) undos = undos + 1
            if (menu_item('&Redo', shortcut='mod+y')) redos = redos + 1
            call menu_end()
            call menu_begin('&View')
            if (menu_item('&Wrap lines', checked=wrap)) then
                wrap = .not. wrap
                wraps = wraps + 1
            end if
            call menu_end()
            call menu_bar_end()
            if (text_input('field', typed)) continue
            if (button('under', 'Under', width=700.0, height=300.0)) under = under + 1
            if (context_menu_begin('under-menu', opened=just)) then
                if (just) openings = openings + 1
                if (menu_item('&Copy', shortcut='mod+c')) copies = copies + 1
                call menu_separator()
                if (menu_item('&Paste')) pastes = pastes + 1
                call context_menu_end()
            end if
            call ui_present()
        end do
    end subroutine frames

    subroutine click(px, py)
        real, intent(in) :: px, py
        call ui_inject_pointer(px, py, .true.)
        call frames(1)
        call ui_inject_pointer(px, py, .false.)
        call frames(2)
    end subroutine click

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', 'FAIL: ' // what
        end if
    end subroutine check

end program test_menus
