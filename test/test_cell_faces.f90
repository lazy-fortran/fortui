program test_cell_faces
    !! Bold and italic cells of a grid, on the painted desktop and read back:
    !! from the faces of the font, or made up where it has none. Every installed
    !! family of the list is tried, so that both ways are taken.
    use, intrinsic :: iso_fortran_env, only: int8, int32
    use fortui
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_fonts, only: font_lookup
    use fortui_text, only: text_cell_size
    use fortui_clusters, only: cluster_join
    use fortui_gui, only: gui_backend_t, gui_read_pixels
    implicit none
    character(16), parameter :: FAMILIES(7) = [character(16) :: "DejaVu Sans Mono", "Liberation Mono", &
        "Noto Sans Mono", "Cascadia Mono", "Menlo", "Monaco", "Andale Mono"]
    integer, parameter :: CW = 40, CH = 60, LEFT = 16, TOP = 16
    integer, parameter :: DOWN = 14 ! room above the row of cells
    integer :: fails = 0, tried = 0, k, stat
    character(len=:), allocatable :: path
    type(gui_backend_t) :: b
    b%offscreen = .true.
    call ui_init(b, 240, 120, "cells", theme_name="fluent-light", stat=stat)
    if (stat /= 0) stop
    do k = 1, size(FAMILIES)
        call font_lookup(FAMILIES(k), "", 0, path)
        if (len(path) == 0) cycle
        tried = tried + 1
        call look_at(trim(FAMILIES(k)))
    end do
    call ui_set_cell_font("DejaVu Sans Mono")
    call font_lookup("DejaVu Sans Mono", "", 0, path)
    if (len(path) > 0) then
        call test_fit()
        call test_lines()
    end if
    call ui_shutdown()
    if (fails > 0) error stop "cell faces: failed"
    print '(a, i0, a)', "cell faces: all checks passed, ", tried, " families"

contains

    subroutine look_at(family)
        character(*), intent(in) :: family
        real :: ink(4), lean(4)
        call ui_set_cell_font(family)
        call show(iachar("H"), ink, lean)
        call check(ink(1) > 100.0, family // ": the regular cell")
        call check(ink(2) > 1.1 * ink(1), family // ": a bold cell is heavier")
        call check(ink(4) > 1.1 * ink(3), family // ": and so is a bold italic one")
        call check(all(lean([3, 4]) > lean([1, 2]) + 2.0), family // ": italic cells lean")
        call check(all(abs(lean([1, 2])) < 1.0), family // ": the others stand")
        ! Lines join their neighbours, so they have no bold or slanted form.
        call show(int(z'253C'), ink, lean)
        call check(ink(1) > 50.0 .and. all(abs(ink - ink(1)) < 0.5) .and. &
            all(abs(lean - lean(1)) < 0.1), family // ": lines are the same in every face")
    end subroutine look_at

    subroutine show(code, ink, lean)
        !! A character in a regular, a bold, an italic and a bold italic cell.
        integer, intent(in) :: code
        real, intent(out) :: ink(4), lean(4)
        integer(int32) :: cp(5), fg(5), bg(5), attr(5)
        integer(int8), allocatable :: px(:, :, :)
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        integer, save :: generation = 0
        integer :: w, h, i
        generation = generation + 1
        cp = code ! a fifth cell: each one gets the same overhang of its neighbour
        fg = ui_rgba(0, 0, 0)
        bg = ui_rgba(255, 255, 255)
        attr = [0, CELL_BOLD, CELL_ITALIC, CELL_BOLD + CELL_ITALIC, 0]
        call ui_frame_begin()
        call canvas_begin("c", view, width=200.0, height=80.0, fill=ui_rgba(255, 255, 255))
        call canvas_cells("cells", generation, 5, 1, cp, fg, bg, attr, 0.0, 0.0, real(5 * CW), &
            real(CH), 40.0)
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, px, w, h)
        do i = 1, 4
            call measure(px, LEFT + (i - 1) * CW, ink(i), lean(i))
        end do
    end subroutine show

    subroutine test_fit()
        !! Characters of other fonts, between letters and in tight rows: drawn,
        !! and nothing of them outside of their cells.
        integer, parameter :: W = 22, H = 40 ! as tight as a DOS font
        integer :: codes(9), k
        integer(int8), allocatable :: px(:, :, :)
        integer(int32) :: cp(4), attr(4)
        character(len=:), allocatable :: path
        real :: dark(8 * W, H + 20), inside, everywhere
        codes = [int(z'4E2D'), int(z'9F98'), int(z'23BF'), int(z'2605'), int(z'2460'), int(z'276F'), int(z'F015'), &
            int(z'1F389'), cluster_join(int(z'1F1E6'), int(z'1F1F9'), .true.)]
        do k = 1, size(codes)
            select case (k)
            case (1:3); call font_lookup("Noto Sans CJK SC", "", 0, path)
            case (7); call font_lookup("* Nerd Font", "", 0, path)
            case (8, 9); call font_lookup("Noto Color Emoji", "", 0, path)
            case default; call font_lookup("DejaVu Sans", "", 0, path)
            end select
            if (len(path) == 0) cycle
            attr = 0
            cp = [32, codes(k), iachar("."), 32]
            if (k <= 2 .or. k >= 8) then
                attr(2:3) = [CELL_WIDE, CELL_CONT]
                cp(3) = 32
            end if
            call grid(cp, attr, real(W), real(H), 40.0, px)
            dark = 1.0 - real(iand(int(px(2, LEFT + 1:LEFT + 8 * W, TOP + DOWN - 9:TOP + DOWN + H + 10)), 255)) / 255.0
            if (attr(2) == 0) dark(2 * W + 1:, :) = 0.0 ! the full stop
            inside = sum(dark(W + 1:merge(3, 2, attr(2) /= 0) * W, 11:H + 10))
            everywhere = sum(dark)
            call check(inside > 60.0, "a character of another font is drawn")
            call check(everywhere - inside < 0.05, "it stays inside its cells")
        end do
    end subroutine test_fit

    subroutine test_lines()
        !! Cell size, underline and strike-through of DejaVu Sans Mono 11 (at 96
        !! dpi) and 28 as xfce4-terminal 1.1 has them.
        real :: w, h
        integer(int8), allocatable :: px(:, :, :)
        integer :: row
        logical :: dark(18)
        call text_cell_size(11.0 * 96.0 / 72.0, w, h)
        call check(nint(w) == 9 .and. nint(h) == 18, "cells of 9 x 18")
        call text_cell_size(9.0 * 96.0 / 72.0, w, h)
        call check(nint(w) == 7 .and. nint(h) == 15, "cells of 7 x 15")
        call grid([32, 32, 32, 32], [CELL_UNDERLINE, CELL_UNDERLINE, 0, 0], 9.0, 18.0, 11.0 * 96.0 / 72.0, px)
        dark = [(iand(int(px(2, LEFT + 4, TOP + DOWN + row)), 255) < 128, row=1, 18)]
        call check(count(dark) == 1 .and. dark(16), "underline in row 15 from 0")
        call grid([32, 32, 32, 32], [CELL_STRIKE, CELL_STRIKE, 0, 0], 9.0, 18.0, 11.0 * 96.0 / 72.0, px)
        dark = [(iand(int(px(2, LEFT + 4, TOP + DOWN + row)), 255) < 128, row=1, 18)]
        call check(count(dark) == 1 .and. dark(11), "strike-through in row 10 from 0")
    end subroutine test_lines

    subroutine grid(cp, attr, w, h, size, px)
        !! Four cells of w x h, black on white, read back.
        integer(int32), intent(in) :: cp(4), attr(4)
        real, intent(in) :: w, h, size
        integer(int8), allocatable, intent(out) :: px(:, :, :)
        integer(int32) :: fg(4), bg(4)
        type(fortui_context_t), pointer :: ctx
        type(canvas_view_t) :: view
        integer, save :: generation = 1000
        integer :: width, height
        generation = generation + 1
        fg = ui_rgba(0, 0, 0)
        bg = ui_rgba(255, 255, 255)
        call ui_frame_begin()
        call canvas_begin("c", view, width=200.0, height=80.0, fill=ui_rgba(255, 255, 255))
        call canvas_cells("cells", generation, 4, 1, cp, fg, bg, attr, 0.0, real(DOWN), &
            4.0 * w, h, size)
        call canvas_end(view)
        call ui_present()
        ctx => get_default_context()
        call gui_read_pixels(ctx%backend, px, width, height)
    end subroutine grid

    subroutine measure(px, x, ink, lean)
        !! Darkness of the cell at x, and how far its upper half is to the right
        !! of its lower one.
        integer(int8), intent(in) :: px(:, :, :)
        integer, intent(in) :: x
        real, intent(out) :: ink, lean
        real :: dark(CW, CH), place(CW)
        integer :: i, first, last, middle
        dark = 1.0 - real(iand(int(px(2, x + 1:x + CW, TOP + 1:TOP + CH)), 255)) / 255.0
        place = [(real(i), i=1, CW)]
        ink = sum(dark)
        lean = 0.0
        if (ink <= 0.0) return
        first = findloc(sum(dark, 1) > 0.5, .true., 1)
        last = findloc(sum(dark, 1) > 0.5, .true., 1, back=.true.)
        middle = (first + last) / 2
        lean = sum(matmul(place, dark(:, first:middle - 4))) / sum(dark(:, first:middle - 4)) - &
            sum(matmul(place, dark(:, middle + 4:last))) / sum(dark(:, middle + 4:last))
    end subroutine measure

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        fails = fails + 1
        print '(2a)', "FAIL: ", what
    end subroutine check

end program test_cell_faces
