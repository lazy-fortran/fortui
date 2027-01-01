program test_canvas_image
    !! Image layers: the store copies pixels only for a new generation or size,
    !! the software raster puts each image pixel where its rectangle says, and a
    !! composed canvas uploads an image once per version on the headless and the
    !! graphical (offscreen) backend.
    use iso_fortran_env, only: int32
    use fortui
    use fortui_backend, only: ui_backend_t
    use fortui_backend_headless, only: headless_backend_t
    use fortui_testing, only: ui_stats, ui_stats_t, ui_layer_uploads
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_CANVAS, LAYER_IMAGE
    use fortui_canvas, only: canvas_store_t
    use fortui_raster, only: raster_t, raster_map_t, raster_resize, raster_canvas, rgb_pack
    use fortui_gui, only: gui_backend_t, gui_read_pixels
    use fortui_testing, only: ui_node_rect
    use fortui_context, only: fortui_context_t, get_default_context
    use iso_fortran_env, only: int8
    implicit none

    integer :: failures = 0
    integer(int32) :: pixels(2, 2)
    integer :: gen
    real :: rect_x

    call test_store()
    call test_raster()
    call scenario(headless_backend_t(), "headless")
    call scenario(gui_backend_t(offscreen=.true.), "gui")
    call test_lent()
    call test_order()
    call test_turned_run()
    call test_minified()

    if (failures > 0) then
        print '(i0,a)', failures, " canvas image checks failed"
        error stop 1
    end if
    print '(a)', " fortui canvas image tests passed"

contains

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            failures = failures + 1
            print '(a)', "FAIL: " // what
        end if
    end subroutine check

    function test_pixels() result(p)
        !! Red, green in the top row; blue, half-transparent white below.
        integer(int32) :: p(2, 2)
        p(1, 1) = ui_rgba(255, 0, 0)
        p(2, 1) = ui_rgba(0, 255, 0)
        p(1, 2) = ui_rgba(0, 0, 255)
        p(2, 2) = ui_rgba(255, 255, 255, 128)
    end function test_pixels

    subroutine test_store()
        type(canvas_store_t) :: store
        integer :: slot, v, iv
        integer(int32) :: big(3, 2)

        slot = store%submit_image("c/img", 1, test_pixels(), [0.0, 0.0, 4.0, 4.0], 1)
        call check(slot > 0, "image layer acquired")
        v = store%layers(slot)%version
        call check(store%layers(slot)%kind == LAYER_IMAGE .and. &
            store%layers(slot)%image_width == 2 .and. &
            store%layers(slot)%image_height == 2, "image kind and size recorded")
        call check(store%layers(slot)%rgba(2) == ui_rgba(0, 255, 0) .and. &
            store%layers(slot)%rgba(3) == ui_rgba(0, 0, 255), "pixels stored row by row")
        iv = store%layers(slot)%index_version
        slot = store%submit_image("c/img", 1, test_pixels(), [1.0, 2.0, 8.0, 8.0], 2)
        call check(store%layers(slot)%version == v, "same generation: no copy")
        call check(all(store%layers(slot)%rect == [1.0, 2.0, 8.0, 8.0]), &
            "rectangle follows every frame")
        call check(store%layers(slot)%index_version == iv + 1, &
            "a moved rectangle is a geometry change")
        slot = store%submit_image("c/img", 1, test_pixels(), [1.0, 2.0, 8.0, 8.0], 3)
        call check(store%layers(slot)%index_version == iv + 1, "same place: no change")
        big = ui_rgba(9, 9, 9)
        slot = store%submit_image("c/img", 1, big, [0.0, 0.0, 3.0, 2.0], 4)
        call check(store%layers(slot)%version == v + 1 .and. &
            store%layers(slot)%image_width == 3, "new size copies despite same generation")
        slot = store%submit_image("c/img", 2, big, [0.0, 0.0, 3.0, 2.0], 5)
        call check(store%layers(slot)%version == v + 2, "new generation copies")
    end subroutine test_store

    subroutine test_raster()
        !! The 2x2 image fills world (1, 1)..(5, 5) of a canvas with zoom 1 at the
        !! frame origin; one logical unit is one raster pixel on an 8x8 black raster.
        type(canvas_store_t) :: store
        type(ui_frame_t) :: frame
        type(ui_node_t) :: node
        type(raster_t) :: r
        integer :: slot, k

        slot = store%submit_image("c/img", 1, test_pixels(), [1.0, 1.0, 4.0, 4.0], 1)
        call frame%reset()
        node%kind = UI_CANVAS
        node%id = "c"
        node%width = 8.0
        node%height = 8.0
        node%fill = ui_rgba(0, 0, 0)
        node%layer_first = 1
        node%layer_count = 1
        k = frame%append_layer(store%ref(slot))
        k = frame%append(node)
        call raster_resize(r, 8, 8)
        call raster_canvas(r, store, frame, node, raster_map_t())
        call check(px(r, 0, 0) == 0 .and. px(r, 5, 5) == 0 .and. px(r, 7, 1) == 0, &
            "outside the rectangle stays the fill")
        call check(px(r, 1, 1) == rgb_pack(255, 0, 0) .and. &
            px(r, 2, 2) == rgb_pack(255, 0, 0), "top-left image pixel")
        call check(px(r, 3, 1) == rgb_pack(0, 255, 0) .and. &
            px(r, 4, 2) == rgb_pack(0, 255, 0), "top-right image pixel")
        call check(px(r, 1, 3) == rgb_pack(0, 0, 255) .and. &
            px(r, 2, 4) == rgb_pack(0, 0, 255), "bottom-left image pixel")
        call check(px(r, 4, 4) == rgb_pack(128, 128, 128), &
            "half-transparent white over black is mid grey")
        ! Zoom 2 with a pan of (-2, 0): world x 1..5 lands on pixels 0..7.
        frame%nodes(1)%canvas_view = canvas_view_t(zoom=2.0, pan_x=-2.0, pan_y=-2.0)
        call raster_canvas(r, store, frame, frame%nodes(1), raster_map_t())
        call check(px(r, 0, 0) == rgb_pack(255, 0, 0) .and. &
            px(r, 3, 3) == rgb_pack(255, 0, 0) .and. &
            px(r, 4, 0) == rgb_pack(0, 255, 0) .and. &
            px(r, 0, 4) == rgb_pack(0, 0, 255), "view zoom and pan apply to images")
    end subroutine test_raster

    integer(int32) function px(r, x, y)
        type(raster_t), intent(in) :: r
        integer, intent(in) :: x, y
        px = r%rgb(1 + x + y * r%width)
    end function px

    subroutine scenario(backend, name)
        class(ui_backend_t), intent(in) :: backend
        character(*), intent(in) :: name
        type(ui_stats_t) :: s0, s
        integer :: stat, u, iu

        call ui_init(backend, 320, 240, "FortUI image", target_fps=0, vsync=.false., &
            stat=stat)
        call check(stat == 0, name // ": init")
        if (stat /= 0) return
        call ui_set_continuous(.true.)
        pixels = test_pixels()
        gen = 1
        rect_x = 0.0
        s0 = ui_stats()
        call compose()
        s = ui_stats()
        call check(s%attribute_uploads - s0%attribute_uploads == 1, &
            name // ": first frame uploads the image once")
        rect_x = 10.0
        call compose()
        call compose()
        call ui_layer_uploads("photo", "img", u, iu)
        call check(u == 1, name // ": moving the image uploads nothing")
        pixels(1, 1) = ui_rgba(0, 0, 0)
        gen = 2
        call compose()
        call ui_layer_uploads("photo", "img", u, iu)
        call check(u == 2, name // ": a new generation uploads once more")
        call ui_shutdown()
        print '(a)', "canvas image: " // name // " done"
    end subroutine scenario

    subroutine compose()
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev

        call ui_frame_begin()
        call canvas_begin("photo", view, ev, width=200.0, height=150.0, &
            fill=ui_rgba(20, 20, 20))
        call canvas_image("img", gen, pixels, rect_x, 0.0, 100.0, 100.0)
        call canvas_end(view)
        call ui_present()
    end subroutine compose

    subroutine test_lent()
        !! A lent picture shows the same as a copied one: at first, after a
        !! change in one place, from another place in memory, after more changes
        !! than are kept and in another size.
        integer(int8), allocatable :: copied(:, :, :, :), lent(:, :, :, :), news(:, :, :, :)
        character(24), parameter :: names(5) = [character(24) :: "first picture", &
            "one changed place", "another place in memory", "many changed places", "another size"]
        integer :: k
        call show_pictures(.false., .false., copied)
        call show_pictures(.true., .false., lent)
        call show_pictures(.true., .true., news)
        do k = 1, 5
            call check(all(copied(:, :, :, k) == lent(:, :, :, k)), "lent: " // trim(names(k)))
            call check(all(copied(:, :, :, k) == news(:, :, :, k)), "without composing: " // trim(names(k)))
            if (k > 1) call check(k == 3 .or. any(copied(:, :, :, k) /= copied(:, :, :, k - 1)), &
                "lent: a new picture for " // trim(names(k)))
        end do
        call check(all(lent(:, :, :, 6) == lent(:, :, :, 5)), "lent: a place not named is not painted")
    end subroutine test_lent

    subroutine show_pictures(is_lent, is_kept, seen)
        logical, intent(in) :: is_lent, is_kept     ! is_kept: as news for the last frame
        integer(int8), allocatable, intent(out) :: seen(:, :, :, :)
        integer(int32), allocatable, target :: a(:, :), b(:, :)
        integer :: none(4, 0), k, many(4, 40), stat
        call ui_init(gui_backend_t(offscreen=.true., cpu_only=.true.), 320, 240, "FortUI lent", &
            target_fps=0, vsync=.false., stat=stat)
        call check(stat == 0, "lent: init")
        if (stat /= 0) return
        allocate (a(200, 150), b(200, 150))
        a = ui_rgba(10, 60, 90)
        call show(a, 1, none, is_lent, is_kept, 1, seen)
        a(50:80, 40:60) = ui_rgba(250, 60, 90)
        call show(a, 2, reshape([49, 39, 31, 21], [4, 1]), is_lent, is_kept, 2, seen)
        b = a
        a = ui_rgba(0, 0, 0)
        call show(b, 2, none, is_lent, is_kept, 3, seen)
        do k = 1, 40 ! a diagonal
            many(:, k) = [4 * k, 3 * k, 1, 1]
            b(4 * k + 1, 3 * k + 1) = ui_rgba(1, 250, 3)
        end do
        call show(b, 3, many, is_lent, is_kept, 4, seen)
        deallocate (a)
        allocate (a(100, 100), source=ui_rgba(70, 80, 90))
        call show(a, 4, none, is_lent, is_kept, 5, seen)
        a = ui_rgba(7, 8, 9)
        call show(a, 5, none, is_lent, is_kept, 6, seen)
        call ui_shutdown()
    end subroutine show_pictures

    subroutine show(picture, generation, areas, is_lent, is_kept, k, seen)
        !! One frame with this picture, read back as seen(:, :, :, k).
        integer(int32), intent(in), contiguous, target :: picture(:, :)
        integer, intent(in) :: generation, areas(:, :), k
        logical, intent(in) :: is_lent, is_kept
        integer(int8), allocatable, intent(inout) :: seen(:, :, :, :)
        integer(int8), allocatable :: pix(:, :, :)
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        integer :: w, h
        logical :: is_shown
        call ui_frame_begin()
        is_shown = .false.
        if (is_kept) then
            call canvas_image_news("lent", "picture", generation, picture, areas, is_shown)
            call check(is_shown .eqv. k > 1 .and. k /= 5, "a picture of the same size is news")
            if (is_shown) is_shown = ui_keep_frame()
            call check(is_shown .eqv. k > 1 .and. k /= 5, "the frame stays")
        end if
        if (.not. is_shown) then
            call canvas_begin("lent", view, ev, width=200.0, height=150.0, fill=ui_rgba(0, 0, 0))
            if (is_lent) then
                call canvas_image_lent("picture", generation, picture, areas, 0.0, 0.0, &
                    real(size(picture, 1)), real(size(picture, 2)))
            else
                call canvas_image("picture", generation, picture, 0.0, 0.0, &
                    real(size(picture, 1)), real(size(picture, 2)))
            end if
            call canvas_end(view)
            call ui_present()
        end if
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        if (.not. allocated(seen)) allocate (seen(size(pix, 1), size(pix, 2), size(pix, 3), 6))
        seen(:, :, :, k) = pix
    end subroutine show

    subroutine test_order()
        !! Rectangles, paths, text and images drawn in the order they came: a
        !! blue path under a red picture, then a green rectangle and a white
        !! path over the picture, and text covered by a later rectangle.
        integer(int8), allocatable :: pix(:, :, :)
        integer :: stat, w, h
        real :: x, y, cw, ch
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        integer(int32) :: red(1, 1)
        call ui_init(gui_backend_t(offscreen=.true., cpu_only=.true.), 320, 240, "FortUI order", &
            target_fps=0, vsync=.false., stat=stat)
        call check(stat == 0, "order: init")
        if (stat /= 0) return
        red = ui_rgba(255, 0, 0)
        call ui_frame_begin()
        call canvas_begin("order", view, ev, width=200.0, height=150.0, fill=ui_rgba(0, 0, 0))
        call canvas_path(reshape([0.0, 0.0, 120.0, 0.0, 120.0, 100.0, 0.0, 100.0], [2, 4]), &
            ui_rgba(0, 0, 255), 0_int32)
        call canvas_image("red", 1, red, 0.0, 0.0, 100.0, 100.0)
        call canvas_rect(10.0, 10.0, 20.0, 20.0, ui_rgba(0, 255, 0))
        call canvas_path(reshape([60.0, 60.0, 90.0, 60.0, 90.0, 90.0, 60.0, 90.0], [2, 4]), &
            ui_rgba(255, 255, 255), 0_int32)
        call canvas_run(130.0, 140.0, "MMMM", 40.0, "", rgba=ui_rgba(255, 255, 255))
        call canvas_rect(125.0, 100.0, 70.0, 45.0, ui_rgba(0, 255, 0))
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(ui_node_rect("order", x, y, cw, ch), "order: the canvas is laid out")
        call check(colour(pix, nint(x + 50), nint(y + 50)) == "r", "order: a picture over the path before it")
        call check(colour(pix, nint(x + 110), nint(y + 50)) == "b", "order: the path beside the picture")
        call check(colour(pix, nint(x + 20), nint(y + 20)) == "g", "order: a rectangle over the picture before it")
        call check(colour(pix, nint(x + 75), nint(y + 75)) == "w", "order: a path over the picture before it")
        call check(count_white(pix, nint(x + 126), nint(y + 101), nint(x + 194), nint(y + 144)) == 0, &
            "order: text under a rectangle after it")
        call ui_shutdown()
    end subroutine test_order

    subroutine test_turned_run()
        !! A run turned a quarter clockwise about its start reads downwards:
        !! its ink lies below the start and right of it, not along the
        !! baseline to the right.
        integer(int8), allocatable :: pix(:, :, :)
        integer :: stat, w, h
        real :: x, y, cw, ch
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        call ui_init(gui_backend_t(offscreen=.true., cpu_only=.true.), 320, 240, "FortUI turn", &
            target_fps=0, vsync=.false., stat=stat)
        call check(stat == 0, "turn: init")
        if (stat /= 0) return
        call ui_frame_begin()
        call canvas_begin("turn", view, ev, width=200.0, height=200.0, fill=ui_rgba(0, 0, 0))
        call canvas_run(50.0, 20.0, "MMMM", 30.0, "", rgba=ui_rgba(255, 255, 255), turn=90)
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(ui_node_rect("turn", x, y, cw, ch), "turn: the canvas is laid out")
        call check(count_white(pix, nint(x + 52), nint(y + 30), nint(x + 80), nint(y + 120)) > 50, &
            "turn: the run's ink below its start")
        call check(count_white(pix, nint(x + 90), nint(y + 0), nint(x + 190), nint(y + 22)) == 0, &
            "turn: none along the unturned baseline")
        call ui_frame_begin()
        call canvas_begin("turn", view, ev, width=200.0, height=200.0, fill=ui_rgba(0, 0, 0))
        call canvas_run(20.0, 20.0, "MMMMMM", 20.0, "", rgba=ui_rgba(255, 255, 255), turn=45)
        call canvas_end(view)
        call ui_present()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(count_white(pix, nint(x + 60), nint(y + 55), nint(x + 80), nint(y + 75)) > 20 .and. &
            count_white(pix, nint(x + 100), nint(y + 5), nint(x + 140), nint(y + 22)) == 0, &
            "turn: an eighth turn runs down to the right")
        call ui_shutdown()
    end subroutine test_turned_run

    subroutine test_minified()
        !! A picture of thin black lines on white, one pixel in four, drawn a
        !! quarter of its size: every pixel a grey between, none black or white.
        integer(int8), allocatable :: pix(:, :, :)
        integer :: stat, w, h, i, j, v, lo, hi
        real :: x, y, cw, ch
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        type(canvas_events_t) :: ev
        integer(int32) :: lines(160, 160)
        call ui_init(gui_backend_t(offscreen=.true., cpu_only=.true.), 320, 240, "FortUI minify", &
            target_fps=0, vsync=.false., stat=stat)
        call check(stat == 0, "minify: init")
        if (stat /= 0) return
        lines = ui_rgba(255, 255, 255)
        do i = 1, 160, 4
            lines(i, :) = ui_rgba(0, 0, 0)
        end do
        call ui_frame_begin()
        call canvas_begin("minify", view, ev, width=200.0, height=200.0, fill=ui_rgba(255, 0, 0))
        call canvas_image("lines", 1, lines, 0.0, 0.0, 40.0, 40.0)
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, pix, w, h)
        call check(ui_node_rect("minify", x, y, cw, ch), "minify: the canvas is laid out")
        lo = 255
        hi = 0
        do j = nint(y + 10), nint(y + 30)
            do i = nint(x + 10), nint(x + 30)
                v = iand(int(pix(1, i, j)), 255)
                lo = min(lo, v)
                hi = max(hi, v)
            end do
        end do
        call check(lo > 120 .and. hi < 250, "minify: thin lines averaged to grey, not dropped or kept black")
        ! an eighth: halved once more from the quarter kept on the CPU
        call ui_frame_begin()
        call canvas_begin("minify", view, ev, width=200.0, height=200.0, fill=ui_rgba(255, 0, 0))
        call canvas_image("lines", 1, lines, 0.0, 0.0, 20.0, 20.0)
        call canvas_end(view)
        call ui_present()
        call gui_read_pixels(ctx%backend, pix, w, h)
        lo = 255
        hi = 0
        do j = nint(y + 4), nint(y + 16)
            do i = nint(x + 4), nint(x + 16)
                v = iand(int(pix(1, i, j)), 255)
                lo = min(lo, v)
                hi = max(hi, v)
            end do
        end do
        ! three white lines and one black average to 191
        call check(lo >= 186 .and. hi <= 196, "minify: an eighth from the quarter is the same grey")
        call ui_shutdown()
    end subroutine test_minified

    integer function count_white(pix, x0, y0, x1, y1) result(n)
        !! The white pixels in the box from (x0, y0) to (x1, y1).
        integer(int8), intent(in) :: pix(:, :, :)
        integer, intent(in) :: x0, y0, x1, y1
        integer :: i, j
        n = 0
        do j = y0, y1
            do i = x0, x1
                if (colour(pix, i, j) == "w") n = n + 1
            end do
        end do
    end function count_white

    character function colour(pix, x, y)
        !! The pixel at (x, y) as r, g, b, w (white) or ? (other).
        integer(int8), intent(in) :: pix(:, :, :)
        integer, intent(in) :: x, y
        integer :: c(3)
        c = iand(int(pix(1:3, x + 1, y + 1)), 255)
        colour = "?"
        if (all(c > 200)) then
            colour = "w"
        else if (c(1) > 200 .and. c(2) < 60 .and. c(3) < 60) then
            colour = "r"
        else if (c(2) > 200 .and. c(1) < 60 .and. c(3) < 60) then
            colour = "g"
        else if (c(3) > 200 .and. c(1) < 60 .and. c(2) < 60) then
            colour = "b"
        end if
    end function colour

end program test_canvas_image
