program test_canvas_sprites
    !! Sprite layers: quads cut from a texture. The store copies quads for a
    !! new generation and always without one; the software raster fills each
    !! quad with its part of the texture, turned and faded as given; the
    !! graphical backend draws them on the GPU and uploads the texture once
    !! however often the quads move.
    use iso_fortran_env, only: int8, int32
    use fortui
    use fortui_testing, only: ui_layer_uploads, ui_node_rect
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_CANVAS, LAYER_SPRITES
    use fortui_canvas, only: canvas_store_t
    use fortui_raster, only: raster_t, raster_map_t, raster_resize, raster_canvas, rgb_pack
    use fortui_gui, only: gui_backend_t, gui_read_pixels, gui_is_available
    use fortui_context, only: fortui_context_t, get_default_context
    implicit none

    integer :: failures = 0
    real :: at_x

    call test_store()
    call test_raster()
    if (gui_is_available()) call test_gui()

    if (failures > 0) then
        print '(i0,a)', failures, " canvas sprite checks failed"
        error stop 1
    end if
    print '(a)', " fortui canvas sprite tests passed"

contains

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            failures = failures + 1
            print '(a)', "FAIL: " // what
        end if
    end subroutine check

    function texture() result(p)
        !! Red on the left half, green on the right.
        integer(int32) :: p(4, 2)
        p(1:2, :) = ui_rgba(255, 0, 0)
        p(3:4, :) = ui_rgba(0, 255, 0)
    end function texture

    function square(x0, y0, x1, y1) result(c)
        real, intent(in) :: x0, y0, x1, y1
        real :: c(2, 4)
        c = reshape([x0, y0, x1, y0, x1, y1, x0, y1], [2, 4])
    end function square

    function half(right) result(uv)
        logical, intent(in) :: right
        real :: uv(2, 4)
        if (right) then
            uv = square(0.5, 0.0, 1.0, 1.0)
        else
            uv = square(0.0, 0.0, 0.5, 1.0)
        end if
    end function half

    subroutine test_store()
        type(canvas_store_t) :: store
        integer :: tex, slot, v
        real :: c(2, 4, 1), uv(2, 4, 1)
        tex = store%submit_image("c/tex", 1, texture(), [0.0, 0.0, 0.0, 0.0], 1)
        c(:, :, 1) = square(0.0, 0.0, 4.0, 4.0)
        uv(:, :, 1) = half(.false.)
        slot = store%submit_sprites("c/s", tex, 1, c, uv, [0.5], 1)
        call check(slot > 0 .and. store%layers(slot)%kind == LAYER_SPRITES, "sprite layer acquired")
        call check(store%layers(slot)%vertex_slot == tex .and. store%layers(slot)%vertex_count == 1, &
            "it names its texture and counts its quads")
        call check(iand(ishft(store%layers(slot)%rgba(1), -24), 255_int32) == 128, "opacity kept")
        v = store%layers(slot)%version
        c = c + 1.0
        slot = store%submit_sprites("c/s", tex, 1, c, uv, [0.5], 2)
        call check(store%layers(slot)%version == v, "same generation: no copy")
        slot = store%submit_sprites("c/s", tex, -1, c, uv, [0.5], 3)
        call check(store%layers(slot)%version == v + 1 .and. store%layers(slot)%xy(1, 1) == 1.0, &
            "no generation: copied")
        slot = store%submit_sprites("c/t", 0, 1, c, uv, [1.0], 4)
        call check(slot == 0, "no texture, no sprites")
    end subroutine test_store

    subroutine test_raster()
        !! On a black 16 x 16 raster at zoom 1: the red half in (1, 1)..(5, 5),
        !! the green half turned a quarter in (8, 1)..(12, 5), the red half at
        !! half opacity in (1, 8)..(5, 12).
        type(canvas_store_t) :: store
        type(ui_frame_t) :: frame
        type(ui_node_t) :: node
        type(raster_t) :: r
        integer :: tex, slot, k
        real :: c(2, 4, 3), uv(2, 4, 3)
        tex = store%submit_image("c/tex", 1, texture(), [0.0, 0.0, 0.0, 0.0], 1)
        c(:, :, 1) = square(1.0, 1.0, 5.0, 5.0)
        c(:, :, 2) = reshape([12.0, 1.0, 12.0, 5.0, 8.0, 5.0, 8.0, 1.0], [2, 4])
        c(:, :, 3) = square(1.0, 8.0, 5.0, 12.0)
        uv(:, :, 1) = half(.false.)
        uv(:, :, 2) = half(.true.)
        uv(:, :, 3) = half(.false.)
        slot = store%submit_sprites("c/s", tex, 1, c, uv, [1.0, 1.0, 0.5], 1)
        call frame%reset()
        node%kind = UI_CANVAS
        node%id = "c"
        node%width = 16.0
        node%height = 16.0
        node%fill = ui_rgba(0, 0, 0)
        node%layer_first = 1
        node%layer_count = 1
        k = frame%append_layer(store%ref(slot))
        k = frame%append(node)
        call raster_resize(r, 16, 16)
        call raster_canvas(r, store, frame, node, raster_map_t())
        call check(px(r, 3, 3) == rgb_pack(255, 0, 0), "the left half, red")
        call check(px(r, 10, 3) == rgb_pack(0, 255, 0), "the right half turned, green")
        call check(px(r, 6, 3) == 0 .and. px(r, 14, 3) == 0 .and. px(r, 3, 14) == 0, &
            "outside the quads the fill")
        call check(abs(iand(ishft(px(r, 3, 10), -16), 255_int32) - 128) <= 2 .and. &
            iand(px(r, 3, 10), 65535_int32) == 0, "half opacity: half red over black")
    end subroutine test_raster

    integer(int32) function px(r, x, y)
        type(raster_t), intent(in) :: r
        integer, intent(in) :: x, y
        px = r%rgb(1 + x + y * r%width)
    end function px

    subroutine test_gui()
        !! An offscreen window: the red half drawn at (10, 10)..(60, 60) of a
        !! dark canvas, then moved right by 80 twice.
        integer(int8), allocatable :: pix(:, :, :)
        integer :: stat, w, h, u, iu
        real :: x, y, cw, ch
        type(fortui_context_t), pointer :: ctx
        call ui_init(gui_backend_t(offscreen=.true.), 320, 240, "FortUI sprites", target_fps=0, &
            vsync=.false., stat=stat)
        call check(stat == 0, "gui: init")
        if (stat /= 0) return
        at_x = 10.0
        call compose()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(ui_node_rect("stage", x, y, cw, ch), "gui: the canvas is laid out")
        call check(red(pix, nint(x + 35), nint(y + 35)), "gui: the sprite is drawn from the texture")
        at_x = 90.0
        call compose()
        at_x = 170.0
        call compose()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(red(pix, nint(x + 195), nint(y + 35)) .and. .not. red(pix, nint(x + 35), nint(y + 35)), &
            "gui: the sprite moved")
        call ui_layer_uploads("stage", "tex", u, iu)
        call check(u == 1, "gui: moving the sprite uploads the texture only once")
        call ui_shutdown()
        print '(a)', "canvas sprites: gui done"
    end subroutine test_gui

    logical function red(pix, x, y)
        integer(int8), intent(in) :: pix(:, :, :)
        integer, intent(in) :: x, y
        red = iand(int(pix(1, x + 1, y + 1)), 255) > 200 .and. iand(int(pix(2, x + 1, y + 1)), 255) < 40
    end function red

    subroutine compose()
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        real :: c(2, 4, 1), uv(2, 4, 1)
        call ui_frame_begin()
        call canvas_begin("stage", view, ev, width=300.0, height=150.0, fill=ui_rgba(20, 20, 20))
        call canvas_texture("tex", 1, texture())
        c(:, :, 1) = square(at_x, 10.0, at_x + 50.0, 60.0)
        uv(:, :, 1) = half(.false.)
        call canvas_sprites("s", "tex", c, uv)
        call canvas_end(view)
        call ui_present()
    end subroutine compose

end program test_canvas_sprites
