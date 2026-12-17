program test_fields
    !! The number field (typing, Enter, arrow keys, step buttons, limits) and
    !! the tree (hidden children of closed items, opening by the arrow,
    !! selecting by the label).
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_inject_text, ui_node_rect, &
        ui_inject_press
    use fortui_input, only: KEY_NONE
    implicit none
    integer :: fails = 0, stat, selected = 0, k
    real :: size_pt = 11.0, x, y, w, h
    character(len=16) :: labels(5)
    integer :: levels(5)
    logical :: open(5)

    labels = [character(len=16) :: 'Introduction', 'Scope', 'Methods', 'Grid', 'Results']
    levels = [1, 2, 1, 2, 1]
    open = .false.
    call ui_init(headless_backend_t(), 600, 600, 'fields', stat=stat)
    call frames(2)

    ! Typing a number and Enter set it; the field shows it again.
    call check(ui_node_rect('size/field', x, y, w, h), 'the number field is composed')
    call click(x + 5.0, y + 5.0)
    call ui_inject_key(KEY_END)
    call frames(1)
    do k = 1, 4
        call ui_inject_key(KEY_BACKSPACE)
        call frames(1)
    end do
    call ui_inject_text('14.5')
    call frames(1)
    call ui_inject_key(KEY_ENTER)
    call frames(2)
    call check(abs(size_pt - 14.5) < 1e-4, 'typed 14.5 becomes the value')
    call ui_inject_key(KEY_ARROW_UP)
    call frames(2)
    call check(abs(size_pt - 15.0) < 1e-4, 'Up adds the step of 0.5')
    call ui_inject_key(KEY_ARROW_DOWN)
    call frames(1)
    call ui_inject_key(KEY_ARROW_DOWN)
    call frames(2)
    call check(abs(size_pt - 14.0) < 1e-4, 'Down takes it off')

    ! The buttons step, and the limits hold.
    call check(ui_node_rect('size/up', x, y, w, h), 'the step buttons are composed')
    call click(x + 2.0, y + 2.0)
    call check(abs(size_pt - 14.5) < 1e-4, 'the up button adds the step')
    size_pt = 71.8
    call frames(1)
    call click(x + 2.0, y + 2.0)
    call check(abs(size_pt - 72.0) < 1e-4, 'the value stays below the maximum')

    ! The tree hides the children of closed items.
    call check(.not. ui_node_rect('outline/item#2', x, y, w, h), 'closed items hide their children')
    call check(ui_node_rect('outline/item#3', x, y, w, h), 'items at the top show')
    call check(ui_node_rect('outline/item#1', x, y, w, h), 'the first item shows')
    call click(x + 6.0, y + 4.0)
    call check(open(1) .and. selected == 0, 'a click on the arrow opens without selecting')
    call check(ui_node_rect('outline/item#2', x, y, w, h), 'the child shows once its parent is open')
    call click(x + 100.0, y + 4.0)
    call check(selected == 2 .and. .not. open(2), 'a click on the label selects')

    call ui_shutdown()
    if (fails > 0) then
        print '(i0,a)', fails, ' field checks failed'
        error stop 1
    end if
    print '(a)', 'fields: all checks passed'

contains

    subroutine frames(n)
        integer, intent(in) :: n
        integer :: f
        do f = 1, n
            call ui_frame_begin()
            if (number_input('size', size_pt, min_value=1.0, max_value=72.0, step=0.5, digits=1)) continue
            if (tree_view('outline', labels, levels, open, selected, height=200.0)) continue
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

end program test_fields
