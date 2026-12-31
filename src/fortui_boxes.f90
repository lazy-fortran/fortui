module fortui_boxes
    !! Lines, blocks, mosaics, braille and powerline separators of cells, drawn to the size of the
    !! cell as terminals do: a font's glyphs leave gaps between cells of another
    !! height than the font's.
    use, intrinsic :: iso_fortran_env, only: int8
    implicit none
    private
    public :: is_box, box_margin, box_coverage

    integer, parameter :: LIGHT = 1, HEAVY = 2, DOUBLE = 3
    integer, parameter :: FINE = 8 ! samples per pixel and direction of slanted edges

    ! The arms of U+2500..U+257F from the middle up, right, down and left, one
    ! decimal digit each: none, light, heavy or double (0: drawn otherwise).
    integer, parameter :: ARMS(0:127) = [ &
         101,  202, 1010, 2020,    0,    0,    0,    0,    0,    0,    0,    0,  110,  210,  120,  220, &
          11,   12,   21,   22, 1100, 1200, 2100, 2200, 1001, 1002, 2001, 2002, 1110, 1210, 2110, 1120, &
        2120, 2210, 1220, 2220, 1011, 1012, 2011, 1021, 2021, 2012, 1022, 2022,  111,  112,  211,  212, &
         121,  122,  221,  222, 1101, 1102, 1201, 1202, 2101, 2102, 2201, 2202, 1111, 1112, 1211, 1212, &
        2111, 1121, 2121, 2112, 2211, 1122, 1221, 2212, 1222, 2122, 2221, 2222,    0,    0,    0,    0, &
         303, 3030,  310,  130,  330,   13,   31,   33, 1300, 3100, 3300, 1003, 3001, 3003, 1310, 3130, &
        3330, 1013, 3031, 3033,  313,  131,  333, 1303, 3101, 3303, 1313, 3131, 3333,    0,    0,    0, &
           0,    0,    0,    0,    1, 1000,  100,   10,    2, 2000,  200,   20,  201, 1020,  102, 2010]
contains

    pure logical function is_box(cp)
        !! Whether box_coverage draws this code point.
        integer, intent(in) :: cp
        is_box = (cp >= int(z'2500') .and. cp <= int(z'259F')) .or. &
            (cp >= int(z'25E2') .and. cp <= int(z'25E5')) .or. &
            (cp >= int(z'2800') .and. cp <= int(z'28FF')) .or. &
            (cp >= int(z'E0B0') .and. cp <= int(z'E0BF')) .or. &
            (cp >= int(z'1FB00') .and. cp <= int(z'1FB3B'))
    end function is_box

    pure integer function box_margin(cp, w) result(margin)
        !! Pixels it needs left and right of the cell: diagonals meet the next
        !! ones at the corners with their full width.
        integer, intent(in) :: cp, w
        margin = 0
        if (cp >= int(z'2571') .and. cp <= int(z'2573')) margin = light_width(w)
    end function box_margin

    function box_coverage(cp, w, h) result(alpha)
        !! The coverage, 0..255, of a w x h cell with its margins.
        integer, intent(in) :: cp, w, h
        integer(int8) :: alpha(w + 2 * box_margin(cp, w), h)
        real :: a(w + 2 * box_margin(cp, w), h)
        a = 0.0
        select case (cp)
        case (int(z'2504'):int(z'250B'))
            call dashes(a, 3 + (cp - int(z'2504')) / 4, btest(cp, 1), btest(cp, 0))
        case (int(z'254C'):int(z'254F'))
            call dashes(a, 2, btest(cp, 1), btest(cp, 0))
        case (int(z'256D'):int(z'2572'), int(z'25E2'):int(z'25E5'), int(z'E0B0'):int(z'E0BF'))
            call slanted(a, cp, w)
        case (int(z'2573')) ! a cross of the two diagonals
            call slanted(a, int(z'2571'), w)
            call slanted(a, int(z'2572'), w)
        case (int(z'2500'):int(z'2503'), int(z'250C'):int(z'254B'), int(z'2550'):int(z'256C'), &
                int(z'2574'):int(z'257F'))
            call lines(a, ARMS(cp - int(z'2500')))
        case (int(z'2580'):int(z'259F'))
            call block(a, cp)
        case (int(z'2800'):int(z'28FF'))
            call braille(a, cp - int(z'2800'))
        case (int(z'1FB00'):int(z'1FB3B'))
            call sextant(a, cp - int(z'1FB00') + 1)
        end select
        alpha = int(nint(255.0 * a), int8)
    end function box_coverage

    pure integer function light_width(w) result(t)
        integer, intent(in) :: w
        t = max(1, w / 5)
    end function light_width

    pure integer function thickness(t, weight)
        !! Across a line of this weight, t being that of a light one.
        integer, intent(in) :: t, weight
        thickness = merge(3 * t, merge(t + 2, t, weight == HEAVY), weight == DOUBLE)
    end function thickness

    subroutine fill(a, x0, x1, y0, y1)
        !! Pixels x0 up to x1 and y0 up to y1, counted from 0, without the ends.
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: x0, x1, y0, y1
        a(max(x0, 0) + 1:min(x1, size(a, 1)), max(y0, 0) + 1:min(y1, size(a, 2))) = 1.0
    end subroutine fill

    subroutine lines(a, code)
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: code
        integer :: up, right, down, left, across, along, t, w, h, k
        integer :: x0, x1, y0, y1       ! where a line across begins and ends
        integer :: xa, xb, ya, yb       ! a double line's outer edges
        logical :: before, after
        w = size(a, 1)
        h = size(a, 2)
        t = light_width(w)
        up = code / 1000
        right = modulo(code / 100, 10)
        down = modulo(code / 10, 10)
        left = modulo(code, 10)
        across = max(left, right)
        along = max(up, down)
        if (max(across, along) < DOUBLE) then
            ! Every arm crosses the lines it meets. Alone it ends as if at a light one.
            x0 = w / 2 - thickness(t, max(along, LIGHT)) / 2
            x1 = x0 + thickness(t, max(along, LIGHT))
            y0 = h / 2 - thickness(t, max(across, LIGHT)) / 2
            y1 = y0 + thickness(t, max(across, LIGHT))
            if (left > 0) call row(0, x1, left)
            if (right > 0) call row(x0, w, right)
            if (up > 0) call column(0, y1, up)
            if (down > 0) call column(y0, h, down)
            return
        end if
        xa = w / 2 - 3 * t / 2
        xb = xa + 3 * t
        ya = h / 2 - 3 * t / 2
        yb = ya + 3 * t
        x0 = w / 2 - t / 2
        x1 = x0 + t
        y0 = h / 2 - t / 2
        y1 = y0 + t
        if (across == DOUBLE .and. along == DOUBLE) then
            ! Each of the two lines turns into its neighbour or runs on.
            do k = 1, 2
                before = merge(up, down, k == 1) > 0
                if (left > 0) call fill(a, 0, merge(xa + t, xb, before), rail(ya, k), rail(ya, k) + t)
                if (right > 0) call fill(a, merge(xb - t, xa, before), w, rail(ya, k), rail(ya, k) + t)
                before = merge(left, right, k == 1) > 0
                if (up > 0) call fill(a, rail(xa, k), rail(xa, k) + t, 0, merge(ya + t, yb, before))
                if (down > 0) call fill(a, rail(xa, k), rail(xa, k) + t, merge(yb - t, ya, before), h)
            end do
        else if (across == DOUBLE) then
            do k = 1, 2
                if (left > 0) call fill(a, 0, merge(x1, w / 2, along > 0), rail(ya, k), rail(ya, k) + t)
                if (right > 0) call fill(a, merge(x0, w / 2, along > 0), w, rail(ya, k), rail(ya, k) + t)
            end do
            after = left > 0 .and. right > 0 .and. .not. (up > 0 .and. down > 0) ! stops at the near line
            if (up > 0) call fill(a, x0, x1, 0, merge(ya + t, yb, after))
            if (down > 0) call fill(a, x0, x1, merge(yb - t, ya, after), h)
        else
            do k = 1, 2
                if (up > 0) call fill(a, rail(xa, k), rail(xa, k) + t, 0, y1)
                if (down > 0) call fill(a, rail(xa, k), rail(xa, k) + t, y0, h)
            end do
            after = up > 0 .and. down > 0 .and. .not. (left > 0 .and. right > 0)
            if (left > 0) call fill(a, 0, merge(xa + t, xb, after), y0, y1)
            if (right > 0) call fill(a, merge(xb - t, xa, after), w, y0, y1)
        end if
    contains
        pure integer function rail(edge, k)
            !! Where the first or second line of a double one begins.
            integer, intent(in) :: edge, k
            rail = edge + merge(0, 2 * t, k == 1)
        end function rail

        subroutine row(from, to, weight)
            integer, intent(in) :: from, to, weight
            integer :: top
            top = h / 2 - thickness(t, weight) / 2
            call fill(a, from, to, top, top + thickness(t, weight))
        end subroutine row

        subroutine column(from, to, weight)
            integer, intent(in) :: from, to, weight
            integer :: edge
            edge = w / 2 - thickness(t, weight) / 2
            call fill(a, edge, edge + thickness(t, weight), from, to)
        end subroutine column
    end subroutine lines

    subroutine dashes(a, n, upright, bold)
        !! n dashes from edge to edge, the gaps half as long.
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: n
        logical, intent(in) :: upright, bold
        real :: unit, part
        integer :: k, i, length, t, from
        length = size(a, merge(2, 1, upright))
        t = thickness(light_width(size(a, 1)), merge(HEAVY, LIGHT, bold))
        from = size(a, merge(1, 2, upright)) / 2 - t / 2
        unit = real(length) / real(3 * n - 1)
        do i = 1, length
            part = 0.0
            do k = 0, n - 1
                part = part + max(0.0, min(real(i), real(3 * k + 2) * unit) - &
                    max(real(i - 1), real(3 * k) * unit))
            end do
            if (upright) then
                a(max(from, 0) + 1:min(from + t, size(a, 1)), i) = part
            else
                a(i, max(from, 0) + 1:min(from + t, size(a, 2))) = part
            end if
        end do
    end subroutine dashes

    subroutine slanted(a, cp, w)
        !! Rounded corners, diagonals and triangles, by the part of each pixel
        !! they cover, painted over what is there. The cell is w wide, the rest
        !! of the picture its margins.
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: cp, w
        integer :: i, j, k, l, n, first
        first = (w - size(a, 1)) / 2
        do j = 1, size(a, 2)
            do i = 1, size(a, 1)
                n = 0
                do l = 1, FINE
                    do k = 1, FINE
                        if (inside(cp, real(first + i - 1) + (real(k) - 0.5) / FINE, real(j - 1) + &
                            (real(l) - 0.5) / FINE, w, size(a, 2), light_width(w))) n = n + 1
                    end do
                end do
                a(i, j) = 1.0 - (1.0 - a(i, j)) * (1.0 - real(n) / real(FINE**2))
            end do
        end do
    end subroutine slanted

    pure logical function inside(cp, x, y, w, h, t)
        integer, intent(in) :: cp, w, h, t
        real, intent(in) :: x, y
        real :: u, v, r, half
        half = 0.5 * real(t)
        u = x / real(w)
        v = y / real(h)
        inside = .false.
        select case (cp)
        case (int(z'E0B0'):int(z'E0B3')) ! an arrow head to the right or left
            if (cp >= int(z'E0B2')) u = 1.0 - u
            r = 1.0 - abs(2.0 * v - 1.0) ! where its edge is
            if (modulo(cp, 2) == 0) then
                inside = u <= r + 1.0e-5 ! the edge belongs to both directions' heads
            else
                inside = abs(u - r) * real(w * h) <= half * hypot(2.0 * real(w), real(h))
            end if
        case (int(z'E0B4'):int(z'E0B7')) ! half an ellipse
            if (cp >= int(z'E0B6')) u = 1.0 - u
            r = hypot(u, 2.0 * v - 1.0)
            inside = r <= 1.0
            if (modulo(cp, 2) == 1) inside = inside .and. &
                hypot(u * real(w) / (real(w) - real(t)), (2.0 * v - 1.0) * real(h) / real(h - 2 * t)) >= 1.0
        case (int(z'E0B8'), int(z'E0BE')) ! the corners, and the lines between them
            inside = merge(u <= v, u >= v, cp == int(z'E0B8'))
        case (int(z'E0BA'), int(z'E0BC'))
            inside = merge(u + v >= 1.0, u + v <= 1.0, cp == int(z'E0BA'))
        case (int(z'256D'):int(z'2570')) ! a quarter of a circle between two light arms
            r = real((w + 2) / 3) - 0.5 * real(modulo(t, 2))
            u = x - (real(w / 2 - t / 2) + half)
            v = y - (real(h / 2 - t / 2) + half)
            if (cp == int(z'256E') .or. cp == int(z'256F')) u = -u
            if (cp >= int(z'256F')) v = -v
            if (u < r .and. v < r) then
                inside = abs(hypot(r - u, r - v) - r) <= half
            else
                inside = (abs(u) <= half .and. v >= r) .or. (abs(v) <= half .and. u >= r)
            end if
        case (int(z'2571'), int(z'E0BB'), int(z'E0BD'))
            inside = abs(u + v - 1.0) * real(w * h) <= half * hypot(real(w), real(h))
        case (int(z'2572'), int(z'E0B9'), int(z'E0BF'))
            inside = abs(u - v) * real(w * h) <= half * hypot(real(w), real(h))
        case (int(z'25E2'))
            inside = u + v >= 1.0
        case (int(z'25E3'))
            inside = u <= v
        case (int(z'25E4'))
            inside = u + v <= 1.0
        case (int(z'25E5'))
            inside = u >= v
        end select
    end function inside

    subroutine block(a, cp)
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: cp
        ! The quarters of U+2596..U+259F: 1 upper left, 2 upper right, 4 lower left, 8 lower right.
        integer, parameter :: QUARTERS(0:9) = [4, 8, 1, 13, 9, 7, 11, 2, 6, 14]
        integer :: w, h, n
        w = size(a, 1)
        h = size(a, 2)
        select case (cp)
        case (int(z'2580'))
            call fill(a, 0, w, 0, h / 2)
        case (int(z'2581'):int(z'2588')) ! eighths from below
            call fill(a, 0, w, h * (int(z'2588') - cp) / 8, h)
        case (int(z'2589'):int(z'258F')) ! eighths from the left
            call fill(a, 0, max(1, w * (int(z'2590') - cp) / 8), 0, h)
        case (int(z'2590'))
            call fill(a, w / 2, w, 0, h)
        case (int(z'2591'):int(z'2593'))
            a = 0.25 * real(cp - int(z'2590'))
        case (int(z'2594'))
            call fill(a, 0, w, 0, max(1, h / 8))
        case (int(z'2595'))
            call fill(a, 7 * w / 8, w, 0, h)
        case (int(z'2596'):int(z'259F'))
            n = QUARTERS(cp - int(z'2596'))
            if (btest(n, 0)) call fill(a, 0, w / 2, 0, h / 2)
            if (btest(n, 1)) call fill(a, w / 2, w, 0, h / 2)
            if (btest(n, 2)) call fill(a, 0, w / 2, h / 2, h)
            if (btest(n, 3)) call fill(a, w / 2, w, h / 2, h)
        end select
    end subroutine block

    subroutine braille(a, dots)
        !! Square dots on whole pixels, two by four fields.
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: dots
        ! The field of each bit, column + 2 * row.
        integer, parameter :: FIELDS(0:7) = [0, 2, 4, 1, 3, 5, 6, 7]
        integer :: k, side, x, y, w, h
        w = size(a, 1)
        h = size(a, 2)
        side = max(1, nint(0.5 * min(real(w) / 2.0, real(h) / 4.0)))
        do k = 0, 7
            if (.not. btest(dots, k)) cycle
            x = (w * (2 * modulo(FIELDS(k), 2) + 1) / 2 - side) / 2
            y = (h * (2 * (FIELDS(k) / 2) + 1) / 4 - side) / 2
            call fill(a, x, x + side, y, y + side)
        end do
    end subroutine braille

    subroutine sextant(a, n)
        !! Two by three fields. The code points count through the patterns, one
        !! bit a field, but for the empty, the full and the half cells.
        real, intent(inout) :: a(:, :)
        integer, intent(in) :: n
        integer :: pattern, k, w, h
        w = size(a, 1)
        h = size(a, 2)
        pattern = n
        if (n > 20) pattern = pattern + 1
        if (n > 40) pattern = pattern + 1
        do k = 0, 5
            if (.not. btest(pattern, k)) cycle
            call fill(a, merge(w / 2, 0, btest(k, 0)), merge(w, w / 2, btest(k, 0)), &
                h * (k / 2) / 3, h * (k / 2 + 1) / 3)
        end do
    end subroutine sextant

end module fortui_boxes
