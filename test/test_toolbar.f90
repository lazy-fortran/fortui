program test_toolbar
    !! Toolbars: a tool button acts on a click, a latched one stays pressed,
    !! a separator stands upright between groups, an unknown icon shows the
    !! label, and the row continues on a further line when it does not fit.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_testing, only: ui_inject_pointer, ui_node_rect, ui_inject_resize
    implicit none
    integer :: fails = 0, stat, opens = 0
    logical :: bold = .false.
    real :: ox, oy, ow, oh, bx, by, bw, bh, sx, sy, sw, sh, qx, qy, qw, qh

    call ui_init(headless_backend_t(), 800, 200, 'toolbar', stat=stat)
    call frames(2)
    call check(ui_node_rect('tools/open', ox, oy, ow, oh), 'the tool button is there')
    call check(abs(ow - oh) <= 1.0, 'a tool button with an icon is square')
    call check(ui_node_rect('tools/sep#1', sx, sy, sw, sh) .and. sh == oh .and. sw < 10.0 .and. &
        sx >= ox + ow, 'the separator stands upright after the first group')
    call check(ui_node_rect('tools/bold', bx, by, bw, bh) .and. bx >= sx + sw, &
        'the next group follows the separator')
    call check(ui_node_rect('tools/odd', qx, qy, qw, qh) .and. qw > qh + 4.0, &
        'a command without a known icon shows its label')

    call click(ox + 4.0, oy + 4.0)
    call check(opens == 1, 'a click on a tool button acts once')
    call click(bx + 4.0, by + 4.0)
    call check(bold, 'a click latches a toggle')
    call click(bx + 4.0, by + 4.0)
    call check(.not. bold, 'a second click releases it')

    call ui_inject_resize(120, 200)
    call frames(3)
    call check(ui_node_rect('tools/open', ox, oy, ow, oh) .and. ui_node_rect('tools/odd', qx, qy, qw, qh) &
        .and. qy > oy, 'a toolbar wider than the window continues on a further line')

    if (fails > 0) error stop 1
    print '(a)', 'test_toolbar: all passed'

contains

    subroutine compose()
        call ui_frame_begin()
        call toolbar_begin('tools')
        if (tool_button('open', 'Open', 'document-open', shortcut='mod+o')) opens = opens + 1
        call toolbar_separator()
        if (tool_button('bold', 'Bold', 'format-text-bold', pressed=bold)) bold = .not. bold
        if (tool_button('odd', 'Odd command', 'no-such-icon')) continue
        call toolbar_end()
        call ui_present()
    end subroutine compose

    subroutine frames(n)
        integer, intent(in) :: n
        integer :: k
        do k = 1, n
            call compose()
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

end program test_toolbar
