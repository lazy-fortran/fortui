program test_canvas_clip
    !! canvas_clip limits what follows to a rectangle until canvas_unclip:
    !! a red bar clipped to its left half, then a green bar drawn whole.
    use iso_fortran_env, only: int8
    use fortui
    use fortui_testing, only: ui_node_rect
    use fortui_gui, only: gui_backend_t, gui_read_pixels, gui_is_available
    use fortui_context, only: fortui_context_t, get_default_context
    implicit none

    integer :: failures = 0

    if (gui_is_available()) call test_gui()
    if (failures > 0) then
        print '(i0,a)', failures, " canvas clip checks failed"
        error stop 1
    end if
    print '(a)', " fortui canvas clip tests passed"

contains

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            failures = failures + 1
            print '(a)', "FAIL: " // what
        end if
    end subroutine check

    subroutine test_gui()
        integer(int8), allocatable :: pix(:, :, :)
        integer :: stat, w, h
        real :: x, y, cw, ch
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        call ui_init(gui_backend_t(offscreen=.true.), 320, 240, "FortUI clip", target_fps=0, &
            vsync=.false., stat=stat)
        call check(stat == 0, "gui: init")
        if (stat /= 0) return
        call ui_frame_begin()
        call canvas_begin("stage", view, ev, width=300.0, height=150.0, fill=ui_rgba(20, 20, 20))
        call canvas_clip(10.0, 10.0, 50.0, 50.0)
        call canvas_rect(10.0, 10.0, 100.0, 50.0, ui_rgba(255, 0, 0))
        call canvas_unclip()
        call canvas_rect(10.0, 80.0, 100.0, 50.0, ui_rgba(0, 255, 0))
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(ui_node_rect("stage", x, y, cw, ch), "gui: the canvas is laid out")
        call check(hue(pix, nint(x + 35), nint(y + 35)) == 1, "gui: red inside the clip")
        call check(hue(pix, nint(x + 85), nint(y + 35)) == 0, "gui: no red outside the clip")
        call check(hue(pix, nint(x + 100), nint(y + 105)) == 2, "gui: green whole after unclip")
        call ui_shutdown()
    end subroutine test_gui

    integer function hue(pix, x, y)
        !! 1 for red, 2 for green, 0 for neither.
        integer(int8), intent(in) :: pix(:, :, :)
        integer, intent(in) :: x, y
        integer :: r, g
        r = iand(int(pix(1, x + 1, y + 1)), 255)
        g = iand(int(pix(2, x + 1, y + 1)), 255)
        hue = 0
        if (r > 200 .and. g < 40) hue = 1
        if (g > 200 .and. r < 40) hue = 2
    end function hue

end program test_canvas_clip
