program test_boxes
    !! Lines and blocks drawn into cells: against what xfce4-terminal 1.1 (VTE)
    !! paints into cells of 7 x 15 pixels, and joining their neighbours at
    !! every cell size.
    use, intrinsic :: iso_fortran_env, only: int8
    use fortui_boxes, only: is_box, box_margin, box_coverage
    implicit none
    integer, parameter :: W = 7, H = 15
    integer, parameter :: SEEN(6) = [int(z'253C'), int(z'2554'), int(z'255F'), int(z'2567'), &
        int(z'2584'), int(z'2523')]
    character(47), parameter :: PICTURE(H) = [ &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ....... ..#.#.. ...#... ....... ..###..", &
        "...#... ..##### ..#.#.. ####### ....... ..#####", &
        "####### ..#.... ..#.### ....... ####### ..#####", &
        "...#... ..#.### ..#.#.. ####### ####### ..#####", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###..", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###..", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###..", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###..", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###..", &
        "...#... ..#.#.. ..#.#.. ....... ####### ..###.."]
    ! Three rows of three cells that belong together: light, heavy, double,
    ! two mixed ones, round corners.
    integer, parameter :: FRAMES(9, 6) = reshape([ &
        int(z'250C'), int(z'252C'), int(z'2510'), int(z'251C'), int(z'253C'), int(z'2524'), &
        int(z'2514'), int(z'2534'), int(z'2518'), &
        int(z'250F'), int(z'2533'), int(z'2513'), int(z'2523'), int(z'254B'), int(z'252B'), &
        int(z'2517'), int(z'253B'), int(z'251B'), &
        int(z'2554'), int(z'2566'), int(z'2557'), int(z'2560'), int(z'256C'), int(z'2563'), &
        int(z'255A'), int(z'2569'), int(z'255D'), &
        int(z'2552'), int(z'2564'), int(z'2555'), int(z'255E'), int(z'256A'), int(z'2561'), &
        int(z'2558'), int(z'2567'), int(z'255B'), &
        int(z'2553'), int(z'2565'), int(z'2556'), int(z'255F'), int(z'256B'), int(z'2562'), &
        int(z'2559'), int(z'2568'), int(z'255C'), &
        int(z'256D'), int(z'252C'), int(z'256E'), int(z'251C'), int(z'253C'), int(z'2524'), &
        int(z'2570'), int(z'2534'), int(z'256F')], [9, 6])
    integer, parameter :: SIZES(2, 5) = reshape([7, 15, 9, 18, 11, 20, 14, 29, 22, 51], [2, 5])
    integer :: failures = 0, k, s

    do k = 1, size(SEEN)
        call check(all(ink(SEEN(k), W, H) > 127 .eqv. drawn(k)), "as xfce4-terminal", SEEN(k), W)
    end do
    do s = 1, size(SIZES, 2)
        do k = 1, size(FRAMES, 2)
            call joins(FRAMES(:, k), SIZES(1, s), SIZES(2, s))
        end do
        call fills(SIZES(1, s), SIZES(2, s))
    end do
    call check(.not. is_box(iachar("-")) .and. .not. is_box(int(z'25A0')), "text is left to fonts", 0, 0)
    if (failures > 0) error stop "cell drawing tests failed"
    print '(a)', "cell drawing tests passed"

contains

    function drawn(k) result(on)
        integer, intent(in) :: k
        logical :: on(W, H)
        integer :: x, y
        do y = 1, H
            do x = 1, W
                on(x, y) = PICTURE(y)(8 * (k - 1) + x:8 * (k - 1) + x) == "#"
            end do
        end do
    end function drawn

    subroutine joins(cells, w, h)
        !! Lines leave a cell where the next one goes on with them.
        integer, intent(in) :: cells(9), w, h
        integer :: a(w, h), b(w, h), k
        do k = 1, 9
            a = ink(cells(k), w, h)
            if (modulo(k, 3) /= 0) then
                b = ink(cells(k + 1), w, h)
                call check(any(a(w, :) > 0) .and. all(a(w, :) == b(1, :)), "joins to the right", cells(k), w)
            end if
            if (k <= 6) then
                b = ink(cells(k + 3), w, h)
                call check(any(a(:, h) > 0) .and. all(a(:, h) == b(:, 1)), "joins below", cells(k), w)
            end if
        end do
    end subroutine joins

    subroutine fills(w, h)
        !! Shares of the cell: shades, halves that complete each other, braille
        !! dots, and powerline arrows, which take half of it.
        integer, intent(in) :: w, h
        real :: whole
        integer :: k
        whole = 255.0 * real(w * h)
        do k = 1, 3
            call check(all(abs(ink(int(z'2590') + k, w, h) - 63.75 * k) < 1.0), "shade", int(z'2590') + k, w)
        end do
        call check(all(ink(int(z'2580'), w, h) + ink(int(z'2584'), w, h) == 255), "halves", int(z'2580'), w)
        call check(all(ink(int(z'258C'), w, h) + ink(int(z'2590'), w, h) == 255), "halves", int(z'258C'), w)
        call check(all(ink(int(z'259A'), w, h) + ink(int(z'259E'), w, h) == 255), "quarters", int(z'259A'), w)
        call check(all(ink(int(z'1FB0E'), w, h) + ink(int(z'1FB2D'), w, h) == 255), "sixths", int(z'1FB0E'), w)
        call check(abs(sum(ink(int(z'E0B0'), w, h)) / whole - 0.5) < 0.02, "arrow head", int(z'E0B0'), w)
        call check(all(ink(int(z'E0B0'), w, h) == mirrored(ink(int(z'E0B2'), w, h))), &
            "arrow heads", int(z'E0B2'), w)
        do k = 0, 7
            call check(sum(ink(int(z'2800') + 2**k, w, h)) * 8 == sum(ink(int(z'28FF'), w, h)), &
                "equal braille dots", int(z'2800') + 2**k, w)
        end do
        call check(box_margin(int(z'2571'), w) > 0 .and. &
            all(abs(ink(int(z'2571'), w, h) - mirrored(ink(int(z'2572'), w, h))) <= 8), "diagonals", int(z'2571'), w)
    end subroutine fills

    function ink(cp, w, h) result(a)
        !! 0..255 in the cell itself.
        integer, intent(in) :: cp, w, h
        integer :: a(w, h), m
        integer(int8), allocatable :: all_of_it(:, :)
        m = box_margin(cp, w)
        all_of_it = box_coverage(cp, w, h)
        a = iand(int(all_of_it(m + 1:m + w, :)), 255)
    end function ink

    pure function mirrored(a) result(b)
        integer, intent(in) :: a(:, :)
        integer :: b(size(a, 1), size(a, 2))
        b = a(size(a, 1):1:-1, :)
    end function mirrored

    subroutine check(ok, what, cp, width)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        integer, intent(in) :: cp, width
        if (ok) return
        failures = failures + 1
        print '(3a, z0, a, i0)', "FAIL: ", what, ", U+", cp, " in a cell of width ", width
    end subroutine check

end program test_boxes
