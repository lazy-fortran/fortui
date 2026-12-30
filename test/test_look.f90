program test_look
    !! What a person sees of the controls, from the pixels of the offscreen
    !! renderer: states differ from the window and from each other, capitals sit
    !! in the middle of their control, a dialog is a neutral shade with its
    !! scroll bar in it, and a disabled classic icon keeps its lines.
    use iso_fortran_env, only: int8
    use fortui
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_gui, only: gui_backend_t, gui_read_pixels
    use fortui_testing, only: ui_node_rect, ui_inject_pointer
    implicit none
    integer(int8), allocatable :: pixels(:, :, :)
    integer :: failures = 0, k
    real, parameter :: scales(4) = [1.0, 1.25, 1.5, 2.0]
    real :: scale
    logical :: dialog = .false.

    do k = 1, size(scales)
        scale = scales(k)
        call open_window()
        call capitals("fluent")
        call ui_shutdown()
    end do
    scale = 1.0
    call open_window()
    call states("fluent")
    call states("fluent-dark")
    call shade()
    call classic_icon()
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "look: all checks passed"

contains

    subroutine open_window()
        integer :: stat
        call ui_init(gui_backend_t(offscreen=.true., scale=scale), 400, 400, "look", stat=stat)
        if (stat /= 0) error stop "no offscreen renderer"
    end subroutine open_window

    subroutine frame(theme)
        character(*), intent(in) :: theme
        type(fortui_context_t), pointer :: ctx
        integer :: i, w, h, volume, row
        call ui_set_theme(theme)
        volume = 0
        do i = 1, 3
            call ui_frame_begin()
            call column_begin(8.0)
            if (button("cap", "HEH")) continue
            if (button("on", "", pressed=.true., width=60.0)) continue
            if (button("off", "", pressed=.false., width=60.0)) continue
            if (slider("rail", 0, 10, volume, width=200.0, enabled=.false.)) continue
            if (button("disk", "", icon="document-save", enabled=.false.)) continue
            if (button("quiet", "", emphasis=UI_EMPHASIS_QUIET, width=60.0)) continue
            call column_end()
            if (dialog) then
                call modal_begin("ask", "Title", width=200.0, height=300.0)
                call scroll_begin("rows", 100.0)
                do row = 1, 20
                    call text(ui_str(row))
                end do
                call scroll_end()
                call modal_end()
            end if
            call ui_present()
        end do
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pixels, w, h)
    end subroutine frame

    subroutine capitals(theme)
        !! As much room above the capitals as below them, up to a pixel.
        character(*), intent(in) :: theme
        real :: x, y, w, h
        integer :: row, first, last, ink
        call frame(theme)
        call check(ui_node_rect("cap", x, y, w, h), "the button is there")
        first = 0
        last = 0
        do row = nint((y + 4.0) * scale), nint((y + h - 4.0) * scale)
            ink = minval(brightness(nint((x + 0.3 * w) * scale), nint((x + 0.7 * w) * scale), row))
            if (ink > 330) cycle
            if (first == 0) first = row
            last = row
        end do
        call check(first > 0, theme // ": the label is drawn")
        call check(abs((first + last + 1) - (2.0 * y + h) * scale) <= 1.0, "capitals in the middle at " // &
            ui_str(nint(100 * scale)) // " %: rows " // ui_str(first) // " to " // ui_str(last))
    end subroutine capitals

    subroutine states(theme)
        character(*), intent(in) :: theme
        integer :: on, off, window
        call frame(theme)
        window = at("cap", 1.5, 0.5)
        on = at("on", 0.5, 0.5)
        off = at("off", 0.5, 0.5)
        call check(abs(on - window) >= 20, theme // ": a pressed toggle stands out from the window")
        call check(abs(on - off) >= 20, theme // ": a pressed toggle differs from another")
        call ui_inject_pointer(18.0, 230.0, .false.)
        call frame(theme)
        call check(abs(at("quiet", 0.5, 0.5) - window) >= 20, theme // ": a quiet button shows under the pointer")
        call ui_inject_pointer(399.0, 399.0, .false.)
        call check(abs(at("rail", 0.6, 0.5) - window) >= 40, theme // ": the rail of a disabled slider shows")
    end subroutine states

    subroutine shade()
        !! The page behind a dialog gets darker and no colour. The thumb of a
        !! list in the dialog lies over the dialog.
        integer :: back(3), i, rows, thumb
        dialog = .true.
        call frame("fluent")
        back = [(iand(int(pixels(i, 390, 10)), 255), i=1, 3)]
        call check(maxval(back) - minval(back) <= 2 .and. maxval(back) < 200, "a neutral shade behind a dialog")
        thumb = 0
        do rows = 60, 200
            if (any(brightness(270, 295, rows) < 690)) thumb = thumb + 1
        end do
        call check(thumb >= 16, "the scroll bar of a list in a dialog shows: " // ui_str(thumb))
        dialog = .false.
    end subroutine shade

    subroutine classic_icon()
        !! The grey of a disabled icon draws lines, not one block.
        real :: x, y, w, h
        integer :: row, grey, all
        call frame("classic")
        call check(ui_node_rect("disk", x, y, w, h), "the button with an icon is there")
        grey = 0
        all = 0
        do row = nint(y + 0.5 * h) - 6, nint(y + 0.5 * h) + 5
            associate (line => brightness(nint(x + 0.5 * w) - 6, nint(x + 0.5 * w) + 5, row))
                grey = grey + count(line < 450)
                all = all + size(line)
            end associate
        end do
        call check(grey > 10, "a disabled classic icon is drawn")
        call check(10 * grey < 8 * all, "a disabled classic icon is no block: " // ui_str(grey) // " of " // ui_str(all))
    end subroutine classic_icon

    integer function at(id, across, down)
        !! Brightness at a fraction of a node's width and height.
        character(*), intent(in) :: id
        real, intent(in) :: across, down
        real :: x, y, w, h
        integer :: one(1)
        at = 0
        if (.not. ui_node_rect(id, x, y, w, h)) return
        one = brightness(nint(x + across * w), nint(x + across * w), nint(y + down * h))
        at = one(1)
    end function at

    function brightness(from, to, row) result(sums)
        !! Red, green and blue added up, 0 to 765, of pixels of a row.
        integer, intent(in) :: from, to, row
        integer :: sums(to - from + 1), x
        do x = from, to
            sums(x - from + 1) = sum(iand(int(pixels(1:3, x + 1, row + 1)), 255))
        end do
    end function brightness

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_look
