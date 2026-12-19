program test_pages
    !! Text runs, rectangles and the page view offscreen:
    !! - measured widths add up over a string and scale with the size;
    !! - Office families resolve to metric-compatible substitutes;
    !! - the view fits the page width, builds only the pages in view, goes to a
    !!   page, and the page's white rectangle and a run's glyphs land where the
    !!   view's transform puts them;
    !! - an image lies above rectangles (the page), not under them;
    !! - a run can draw a glyph by its index;
    !! - a path fills its inside only and strokes its segments;
    !! - the CPU renderer and Vulkan (where there is a GPU) draw the same page;
    !! - a frame that uses more font sizes than there are font slots leaves the
    !!   next frame's glyphs as they were.
    use iso_fortran_env, only: int8, int32
    use fortui
    use fortui_measure, only: ui_font_substitute
    use fortui_gui, only: gui_backend_t, gui_read_pixels
    use fortui_context, only: fortui_context_t, get_default_context
    use fortfont, only: font_t, font_open_file, font_glyph_index
    implicit none
    integer :: failures = 0, m_glyph = 0
    type(page_view_t) :: pv
    integer(int8), allocatable :: cpu(:, :, :), gpu(:, :, :), before(:, :, :), after(:, :, :)
    logical :: have_gpu

    call test_measure()
    call find_glyph()
    call render(.true., cpu, 1)
    call test_view_and_pixels()
    call render(.false., gpu, 1, have_gpu)
    if (have_gpu) then
        call check(similar(cpu, gpu), "CPU and Vulkan draw the same page")
    else
        print '(a)', " no GPU: the Vulkan comparison was skipped"
    end if
    call render(.true., before, 1)
    call render(.true., after, 2)
    call check(similar(before, after, 0), "glyphs unchanged after a frame with more sizes than slots")
    if (failures > 0) then
        print '(i0,a)', failures, " page checks failed"
        error stop 1
    end if
    print '(a)', " fortui page tests passed"

contains

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

    subroutine test_measure()
        real :: a, b, ab, big, asc, desc, h
        character(len=:), allocatable :: path
        integer :: idx
        a = ui_text_advance("Carlito", .false., .false., 11.0, "A")
        b = ui_text_advance("Carlito", .false., .false., 11.0, "g")
        ab = ui_text_advance("Carlito", .false., .false., 11.0, "Ag")
        big = ui_text_advance("Carlito", .false., .false., 22.0, "Ag")
        call check(a > 0.0 .and. abs(ab - (a + b)) < 1.0e-4, "widths add up")
        call check(abs(big - 2.0 * ab) < 1.0e-3, "widths scale with the size")
        if (ui_font_used("DejaVu Sans", .false., .false.) == "DejaVu Sans") then
            a = ui_text_advance("DejaVu Sans", .false., .false., 11.0, "AV")
            b = ui_text_advance("DejaVu Sans", .false., .false., 11.0, "AV", kern=.true.)
            call check(b < a - 0.1, "kerning draws A and V together")
            call check(.not. ui_font_east_asian("DejaVu Sans", .false., .false.), "a Latin font is not East Asian")
        end if
        if (ui_font_used("Noto Sans CJK KR", .false., .false.) == "Noto Sans CJK KR") &
            call check(ui_font_east_asian("Noto Sans CJK KR", .false., .false., a, b) .and. a > 0.5 .and. &
            b > 0.0, "a Korean font is East Asian, with its Windows ascent and descent")
        call check(ui_font_substitute("Calibri") == "Carlito" .and. &
            ui_font_substitute("Times New Roman") == "Liberation Serif", "Office substitutes")
        call ui_font_metrics("Carlito", .false., .false., 11.0, asc, desc, h)
        call check(asc > 0.0 .and. desc > 0.0 .and. h >= asc + desc - 1.0e-4, "line metrics")
        ! a line as high as Windows' ascent and descent where they exceed the
        ! typographic ones, as in Word (C059: 1.418 against 1.2 of the size)
        if (ui_font_used("C059", .false., .false.) == "C059") then
            call ui_font_metrics("C059", .false., .false., 10.0, asc, desc, h)
            call check(abs(h - 14.18) < 0.01, "a line as high as the Windows ascent and descent")
        end if
        call check(ui_text_advance("Calibri", .true., .false., 11.0, "Bold") > 0.0, &
            "an absent family still measures")
        call ui_font_file("Calibri", .false., .false., path, idx)
        call check(len(path) > 0 .and. idx >= 0, "a font file measures a substituted family")
        if (ui_font_used("Calibri", .false., .false.) == "Carlito") &
            call check(index(path, "Carlito") > 0, "the substitute's own file")
    end subroutine test_measure

    subroutine find_glyph()
        !! The index of M in the file that draws Carlito.
        type(font_t) :: font
        character(len=:), allocatable :: path
        integer :: idx
        call ui_font_file("Carlito", .false., .false., path, idx)
        if (len(path) == 0) return
        if (font_open_file(font, path, 20, idx)) m_glyph = font_glyph_index(font, 77)
    end subroutine find_glyph

    subroutine compose(sizes)
        integer, intent(in) :: sizes
        integer :: k, j
        real :: x0, y0
        call ui_frame_begin()
        call page_view_begin("doc", pv, [200.0, 200.0, 200.0], [280.0, 280.0, 280.0])
        do k = pv%first, pv%last
            call page_view_origin(pv, k, x0, y0)
            call canvas_rect(x0 + 20.0, y0 + 100.0, 60.0, 4.0, ui_rgba(200, 0, 0))
            ! a filled triangle and a stroked polyline
            call canvas_path(reshape([x0 + 165.0, y0 + 75.0, x0 + 195.0, y0 + 75.0, x0 + 165.0, y0 + 110.0], &
                [2, 3]), ui_rgba(0, 0, 200), 0)
            call canvas_path(reshape([x0 + 20.0, y0 + 110.0, x0 + 60.0, y0 + 130.0], [2, 2]), 0, &
                ui_rgba(0, 0, 0), 2.0, closed=.false.)
            call canvas_run(x0 + 20.0, y0 + 40.0, "Ag", 20.0, "Carlito")
            call canvas_run(x0 + 20.0, y0 + 150.0, "MMMM", 20.0, "Carlito", scale=0.5)
            ! a glyph by its index, standing for no character
            call canvas_run(x0 + 120.0, y0 + 130.0, "", 20.0, "Carlito", glyph=m_glyph)
            call canvas_image("pic", 1, reshape([(ui_rgba(0, 160, 0), j = 1, 16)], [4, 4]), &
                x0 + 120.0, y0 + 30.0, 40.0, 40.0)
            if (sizes > 1) then
                do j = 1, 80
                    call canvas_run(x0 + 100.0, y0 + 200.0, "x", 4.0 + 0.25 * j, "Carlito")
                end do
            end if
        end do
        call page_view_end(pv)
        call ui_present()
    end subroutine compose

    subroutine render(cpu_only, px, sizes, gpu_used)
        logical, intent(in) :: cpu_only
        integer(int8), allocatable, intent(out) :: px(:, :, :)
        integer, intent(in) :: sizes
        logical, intent(out), optional :: gpu_used
        type(gui_backend_t) :: b
        type(fortui_context_t), pointer :: ctx
        integer :: stat, w, h
        b%offscreen = .true.
        b%cpu_only = cpu_only
        pv = page_view_t()
        call ui_init(b, 400, 300, "pages", stat=stat, theme_name="fluent-light")
        call check(stat == 0, "offscreen init")
        allocate (px(4, 0, 0))
        if (present(gpu_used)) gpu_used = .false.
        if (stat /= 0) return
        call ui_set_theme("fluent-light")
        call compose(1)
        if (sizes > 1) call compose(sizes)
        call compose(1)
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, px, w, h)
        select type (be => ctx%backend)
        type is (gui_backend_t)
            if (present(gpu_used)) gpu_used = be%gpu
        end select
        call ui_shutdown()
    end subroutine render

    subroutine test_view_and_pixels()
        !! Window pixels: the canvas starts inside the theme's window margin.
        integer :: x, y, dark, red
        real :: z, ox, oy
        call check(pv%count == 3 .and. pv%first == 1 .and. pv%last == 1, "only the first page is built")
        z = pv%zoom
        call check(abs(z - (pv%width - 2.0 * pv%gap) / 200.0) < 1.0e-3, "zoom fits the width")
        if (size(cpu, 2) < 400) return
        ox = 0.5 * (400.0 - pv%width) + pv%view%pan_x
        oy = 0.5 * (400.0 - pv%width) + pv%view%pan_y
        ! the page is white between the run and the rectangle
        call check(is_rgb(cpu, nint(ox + 150.0 * z), nint(oy + 70.0 * z), 255, 255, 255), &
            "the page is white")
        dark = 0
        do y = nint(oy + 20.0 * z), nint(oy + 46.0 * z)
            do x = nint(ox + 18.0 * z), nint(ox + 50.0 * z)
                if (iand(int(cpu(1, x + 1, y + 1)), 255) < 96) dark = dark + 1
            end do
        end do
        call check(dark > 40, "the run's glyphs are drawn at its baseline")
        ! "MMMM" at half its width ends before 40 world units (68 unscaled)
        dark = 0
        red = 0
        do y = nint(oy + 136.0 * z), nint(oy + 150.0 * z)
            do x = nint(ox + 20.0 * z), nint(ox + 90.0 * z)
                if (iand(int(cpu(1, x + 1, y + 1)), 255) >= 96) cycle
                if (x < nint(ox + 60.0 * z)) then
                    dark = dark + 1
                else
                    red = red + 1
                end if
            end do
        end do
        call check(dark > 20 .and. red == 0, "a run's characters drawn at its width")
        dark = 0
        do y = nint(oy + 116.0 * z), nint(oy + 130.0 * z)
            do x = nint(ox + 120.0 * z), nint(ox + 140.0 * z)
                if (iand(int(cpu(1, x + 1, y + 1)), 255) < 96) dark = dark + 1
            end do
        end do
        call check(m_glyph > 0 .and. dark > 20, "a glyph drawn by its index")
        red = 0
        do x = nint(ox + 22.0 * z), nint(ox + 78.0 * z)
            if (is_rgb(cpu, x, nint(oy + 102.0 * z), 200, 0, 0)) red = red + 1
        end do
        call check(red > 50, "the rectangle is drawn at its world position")
        call check(is_rgb(cpu, nint(ox + 170.0 * z), nint(oy + 80.0 * z), 0, 0, 200), "a path's inside is filled")
        call check(is_rgb(cpu, nint(ox + 192.0 * z), nint(oy + 105.0 * z), 255, 255, 255), &
            "a path's outside is not")
        call check(.not. is_rgb(cpu, nint(ox + 40.0 * z), nint(oy + 120.0 * z), 255, 255, 255) .and. &
            is_rgb(cpu, nint(ox + 50.0 * z), nint(oy + 112.0 * z), 255, 255, 255), "a stroke along its segment")
        call check(is_rgb(cpu, nint(ox + 140.0 * z), nint(oy + 50.0 * z), 0, 160, 0), &
            "an image on a page shows above the page's rectangle")
        call check(is_rgb(cpu, nint(0.5 * (400.0 - pv%width)) + 2, nint(oy) - 4, int(z'E6'), &
            int(z'E6'), int(z'E6')), "workspace around the pages")
        call check(pv%view%pan_y > 0.0, "a gap shows above the first page")
        call page_view_go(pv, 3)
        call check(pv%scroll > 2.0 * 280.0, "going to page 3 scrolls past the first two")
    end subroutine test_view_and_pixels

    logical function is_rgb(px, x, y, r, g, b)
        integer(int8), intent(in) :: px(:, :, :)
        integer, intent(in) :: x, y, r, g, b
        is_rgb = abs(iand(int(px(1, x + 1, y + 1)), 255) - r) <= 2 .and. &
            abs(iand(int(px(2, x + 1, y + 1)), 255) - g) <= 2 .and. &
            abs(iand(int(px(3, x + 1, y + 1)), 255) - b) <= 2
    end function is_rgb

    logical function similar(a, b, tolerance)
        !! At most 0.5 % of pixels differ by more than `tolerance` (default 64) in a channel.
        integer(int8), intent(in) :: a(:, :, :), b(:, :, :)
        integer, intent(in), optional :: tolerance
        integer :: x, y, c, off, tol
        tol = 64
        if (present(tolerance)) tol = tolerance
        similar = all(shape(a) == shape(b))
        if (.not. similar .or. size(a) == 0) return
        off = 0
        do y = 1, size(a, 3)
            do x = 1, size(a, 2)
                do c = 1, 3
                    if (abs(iand(int(a(c, x, y)), 255) - iand(int(b(c, x, y)), 255)) > tol) then
                        off = off + 1
                        exit
                    end if
                end do
            end do
        end do
        similar = off * 200 <= size(a, 2) * size(a, 3)
        if (present(tolerance)) similar = off == 0
    end function similar

end program test_pages
