program test_overlay
    !! Floats: a popup gets a surface of its own; an overlay (KIND_OVERLAY)
    !! has none, so the page shows around what it holds.
    use iso_fortran_env, only: int8
    use fortui
    use fortui_layout, only: float_begin, float_end, KIND_POPUP, KIND_OVERLAY
    use fortui_gui, only: gui_backend_t, gui_read_pixels, gui_is_available
    use fortui_context, only: fortui_context_t, get_default_context
    implicit none
    integer :: failures = 0
    integer(int8), allocatable :: px(:, :, :)
    integer :: stat, w, h
    type(fortui_context_t), pointer :: ctx
    if (.not. gui_is_available()) then
        print '(a)', "overlay: no graphical backend, skipped"
        stop
    end if
    call ui_init(gui_backend_t(offscreen=.true.), 400, 300, "overlay", target_fps=0, vsync=.false., stat=stat, &
        theme_name="fluent")
    if (stat /= 0) error stop "init"
    call ui_set_window_background(ui_rgba(255, 0, 255))
    call compose()
    call compose()
    ctx => get_default_context()
    call gui_read_pixels(ctx%backend, px, w, h)
    call check(magenta(300, 210), "the page shows inside an overlay beside what it holds")
    call check(.not. magenta(80, 210), "a popup has a surface of its own")
    call ui_shutdown()
    if (failures > 0) error stop "overlay tests failed"
    print '(a)', "overlay: all checks passed"
contains
    subroutine compose()
        call ui_frame_begin()
        call float_begin("pop", 20.0, 200.0, 100.0, KIND_POPUP)
        call text("menu")
        call float_end()
        call float_begin("over", 140.0, 200.0, 200.0, KIND_OVERLAY)
        call text("x")
        call float_end()
        call ui_present()
    end subroutine compose

    logical function magenta(x, y)
        integer, intent(in) :: x, y
        magenta = iand(int(px(1, x + 1, y + 1)), 255) > 240 .and. iand(int(px(2, x + 1, y + 1)), 255) < 20 .and. &
            iand(int(px(3, x + 1, y + 1)), 255) > 240
    end function magenta

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check
end program test_overlay
