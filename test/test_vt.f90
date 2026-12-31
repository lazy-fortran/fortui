program test_vt
    !! The terminal engine against xterm behaviour: cursor addressing, erasing,
    !! scroll regions, insert and delete, the alternate screen, wide
    !! characters, autowrap, the scrollback ring, resizing and key encoding.
    use iso_fortran_env, only: int32
    use fortui_vt
    use fortui_text, only: utf8_encode
    use fortui_clusters, only: cluster_is_emoji
    implicit none

    type(vt_t) :: vt
    integer :: failures = 0, k
    character(len=*), parameter :: E = achar(27)
    character(len=:), allocatable :: out

    call vt_open(vt, 5, 10, scrollback=20)
    call feed("hello" // achar(13) // achar(10) // "world")
    call check(row(0) == "hello" .and. row(1) == "world", "text and CR LF")
    call check(vt%cr == 1 .and. vt%cc == 5, "cursor after text")

    call feed(E // "[2;3H" // "X")
    call check(row(1) == "woXld", "CUP is 1-based")
    call feed(E // "[1;1H" // E // "[K")
    call check(row(0) == "", "EL erases to the end")
    call feed(E // "[2J" // E // "[H" // "abc" // E // "[1D" // E // "[@" // "Z")
    call check(row(0) == "abZc", "ICH inserts")
    call feed(E // "[1;1H" // E // "[2P")
    call check(row(0) == "Zc", "DCH deletes")

    ! Autowrap at the right margin, deferred until the next character.
    call feed(E // "[2J" // E // "[H" // "0123456789")
    call check(vt%cr == 0 .and. vt%cc == 9, "deferred wrap")
    call feed("A")
    call check(row(1) == "A", "wrap on the next character")

    ! Text ending at the right margin of the last row, then an escape: no
    ! scrolling (fed in one piece, as programs write it).
    call feed(E // "[2J" // E // "[5;1H" // "0123456789" // E // "(B" // E // "[1;1H" // "top")
    call check(row(4) == "0123456789" .and. row(0) == "top" .and. vt%sb_count == 0, &
        "no wrap without a following character")

    ! A new colour between two lines keeps the wrap (the Windows console
    ! separates lines so).
    call feed(E // "[2J" // E // "[H" // "0123456789" // E // "[31m" // "A" // E // "[m")
    call check(row(0) == "0123456789" .and. row(1) == "A", "a colour keeps the deferred wrap")

    ! Scroll region: line feed at its bottom scrolls only the region.
    call feed(E // "[2J" // E // "[H" // "1" // achar(13) // achar(10) // "2" // achar(13) // &
        achar(10) // "3" // achar(13) // achar(10) // "4" // achar(13) // achar(10) // "5")
    call feed(E // "[2;4r" // E // "[4;1H" // achar(10))
    call check(row(0) == "1" .and. row(1) == "3" .and. row(3) == "" .and. row(4) == "5", &
        "scroll region")
    call check(vt%sb_count == 0, "region scrolls do not feed the scrollback")
    call feed(E // "[r" // E // "[2;1H" // E // "[L")
    call check(row(1) == "" .and. row(2) == "3", "IL")
    call feed(E // "[M")
    call check(row(1) == "3", "DL")

    ! Whole-screen scrolling goes into the scrollback ring.
    call feed(E // "[2J" // E // "[H" // repeat("x" // achar(13) // achar(10), 7) // "y")
    call check(vt%sb_count == 3 .and. row(-1) == "x" .and. row(4) == "y", "scrollback")

    ! Alternate screen keeps the main one.
    call feed(E // "[?1049h" // "alt")
    call check(vt%alt .and. index(row(vt%cr), "alt") > 0 .and. row(0) == "", &
        "alternate screen (cursor stays, screen cleared)")
    call feed(E // "[?1049l")
    call check(.not. vt%alt .and. row(4) == "y", "main screen back")

    ! Wide characters take two cells.
    call feed(E // "[2J" // E // "[H" // char(228) // char(184) // char(173) // "a")
    call check(vt%cp(1, vt_line(vt, 0)) == 20013 .and. &
        iand(vt%attr(2, vt_line(vt, 0)), VT_CONT) /= 0 .and. vt%cp(3, vt_line(vt, 0)) == 97, &
        "wide character")

    ! Colours: palette, bold is bright, RGB, reverse.
    call feed(E // "[2J" // E // "[H" // E // "[34mb" // E // "[1mB" // E // &
        "[0;38;2;10;20;30mr" // E // "[0;7mv" // E // "[0m")
    call check(vt%fg(1, vt_line(vt, 0)) == vt%palette(4), "blue")
    call check(vt%fg(2, vt_line(vt, 0)) == vt%palette(12), "bold blue is bright")
    call check(vt%fg(3, vt_line(vt, 0)) == int(z'FF1E140A', int32), "RGB colour")
    call check(vt%bg(4, vt_line(vt, 0)) == vt%default_fg, "reverse")

    ! Replies.
    call feed(E // "[3;4H" // E // "[6n" // E // "[c")
    call vt_take_output(vt, out)
    call check(out == E // "[3;4R" // E // "[?62;4;22c", "cursor report and attributes")

    ! Lines that were never on the screen may hold anything.
    call vt_open(vt, 5, 10, scrollback=20)
    vt%cp(:, 5:) = 88
    call feed(repeat(achar(10), 30))
    call check(vt%sb_count == 20 .and. all([(row(k) == "", k=-20, 4)]), "blank lines come in below")
    vt%cp = 88
    call feed(E // "c")
    call check(all([(row(k) == "", k=0, 4)]), "a reset clears the screen")
    call feed(repeat("x" // achar(10), 12))
    call vt_resize(vt, 9, 10)
    call check(vt%cr == 4 .and. all([(row(k) == "", k=5, 8)]), "a taller screen has blank lines below")

    ! Resize: a shorter screen moves lines above the cursor into the scrollback.
    call vt_open(vt, 5, 10, scrollback=20)
    call feed("a" // achar(13) // achar(10) // "b" // achar(13) // achar(10) // "c" // &
        achar(13) // achar(10) // "d")
    call vt_resize(vt, 2, 8)
    call check(row(0) == "c" .and. row(1) == "d" .and. row(-1) == "b" .and. vt%cr == 1, &
        "resize keeps the cursor line")

    ! Size reports: none before the program asks, one at once when it does.
    call vt_tell_size(vt)
    vt%cell_px_w = 9
    vt%cell_px_h = 20
    call feed(E // "[?2048$p" // E // "[?2048h" // E // "[?2048$p")
    call vt_resize(vt, 3, 7)
    call vt_tell_size(vt)
    call feed(E // "[?2048l")
    call vt_tell_size(vt)
    call vt_take_output(vt, out)
    call check(out == E // "[?2048;2$y" // E // "[48;2;8;40;72t" // E // "[?2048;1$y" // &
        E // "[48;3;7;60;63t", "size reports")

    ! Keys.
    call vt_key(vt, 5, 0, .false., .false., .false.)
    call vt_key(vt, 0, iachar("c"), .false., .false., .true.)
    call vt_key(vt, 7, 0, .false., .false., .true.)
    call vt_key(vt, 105, 0, .false., .false., .false.)
    call vt_take_output(vt, out)
    call check(out == E // "[A" // achar(3) // E // "[1;5D" // E // "[15~", "key encoding")
    call feed(E // "[?1h")
    call vt_key(vt, 5, 0, .false., .false., .false.)
    call vt_take_output(vt, out)
    call check(out == E // "OA", "application cursor keys")

    call feed(E // "c")
    call vt_set_colors(vt, int(z'FF102030', int32), int(z'FFFFFFFF', int32))
    call check(all(vt%fg(:, vt_line(vt, 0)) == int(z'FF102030', int32)), &
        "empty cells have the new default colour, as the cursor on them")

    call test_widths()
    call test_clusters()

    if (failures > 0) error stop "terminal engine tests failed"
    print *, "fortui terminal engine tests passed"

contains

    subroutine feed(s)
        character(*), intent(in) :: s
        integer :: pos, ev
        pos = 1
        do while (pos <= len(s))
            call vt_feed(vt, s, pos, ev)
        end do
    end subroutine feed

    subroutine test_widths()
        !! Widths as Unicode 16 has them: EastAsianWidth.txt, and 0 for marks.
        integer, parameter :: CELLS(2, 14) = reshape([int(z'26A1'), 2, int(z'2705'), 2, &
            int(z'2764'), 1, int(z'26A0'), 1, int(z'1F321'), 1, int(z'1F389'), 2, int(z'1FAE0'), 2, &
            int(z'3042'), 2, int(z'FF76'), 1, int(z'FF21'), 2, int(z'303F'), 1, int(z'0E31'), 0, &
            int(z'0301'), 0, int(z'F015'), 1], [2, 14])
        integer :: j
        do j = 1, size(CELLS, 2)
            call check(char_width(CELLS(1, j)) == CELLS(2, j), "width of " // utf8_encode(CELLS(1, j)))
        end do
    end subroutine test_widths

    subroutine test_clusters()
        !! What programs and tmux 3.8 count as one place takes one: the cell
        !! holds all of it and gives it back when copied.
        integer, parameter :: Z = int(z'200D'), V = int(z'FE0F')
        call one([int(z'1F1E6'), int(z'1F1F9')], 2, "a flag")
        call one([int(z'1F44D'), int(z'1F3FD')], 2, "a skin tone")
        call one([int(z'261D'), int(z'1F3FD')], 2, "a skin tone on a narrow hand")
        call one([int(z'1F468'), Z, int(z'1F469'), Z, int(z'1F467'), Z, int(z'1F466')], 2, "a family")
        call one([int(z'1F3F3'), V, Z, int(z'1F308')], 2, "a joined flag")
        call one([int(z'2764'), V], 2, "a coloured heart")
        call one([iachar("1"), V, int(z'20E3')], 2, "a keycap")
        call one([int(z'1F3F4'), int(z'E0067'), int(z'E0062'), int(z'E007F')], 2, "a tag flag")
        call one([iachar("x"), int(z'0302')], 1, "a letter with a mark")
        call feed(E // "c" // text([int(z'1F1E6'), int(z'1F1F9'), int(z'1F1E9'), int(z'1F1EA')]))
        call check(vt%cc == 4 .and. vt%cp(3, vt_line(vt, 0)) /= vt%cp(1, vt_line(vt, 0)), "two flags")
        call feed(E // "c" // text([int(z'2605'), int(z'1F3FD')]))
        call check(vt%cc == 3 .and. vt%cp(1, vt_line(vt, 0)) == int(z'2605'), "a star takes no skin tone")
        call feed(E // "c" // text([int(z'1F1E6')]) // E // "[1;5H" // E // "[1;2H" // "b" // E // &
            "[1;2H" // text([int(z'1F1F9')]))
        call check(vt%cp(2, vt_line(vt, 0)) == int(z'1F1F9'), "half a flag written elsewhere is alone")
        ! Composed characters are the font's own.
        call feed(E // "c" // text([iachar("e"), int(z'0301'), int(z'1112'), int(z'1161'), int(z'11AB')]))
        call check(vt%cc == 3 .and. vt%cp(1, vt_line(vt, 0)) == int(z'E9') .and. &
            vt%cp(2, vt_line(vt, 0)) == int(z'D55C'), "letters and syllables compose")
        ! At the right margin nothing moves to the next line.
        call feed(E // "c" // E // "[1;10H" // text([int(z'2764'), V]) // "a")
        call check(vt%cp(1, vt_line(vt, 1)) == iachar("a"), "a heart in the last column")
        call feed(E // "c" // text([int(z'0301')]) // "a")
        call check(vt%cp(1, vt_line(vt, 0)) == iachar("a"), "a mark with nothing before it")
        call vt_take_output(vt, out)
        call feed(E // "[?2027$p")
        call vt_take_output(vt, out)
        call check(out == E // "[?2027;3$y", "programs can ask for it (mode 2027)")
    end subroutine test_clusters

    subroutine one(points, width, what)
        !! Printed code point by code point over itself, as tmux does.
        integer, intent(in) :: points(:), width
        character(len=*), intent(in) :: what
        integer :: j, cell
        call feed(E // "c")
        do j = 1, size(points)
            call feed(E // "[1;1H" // text(points(:j)))
        end do
        call check(vt%cc == width, what // " takes its cells")
        cell = vt%cp(1, vt_line(vt, 0))
        call check(utf8_encode(cell) == text(points), what // " is copied whole")
        call check(cluster_is_emoji(cell) .eqv. width == 2, what // " in colour or not")
        call feed("|")
        call check(vt%cp(width + 1, vt_line(vt, 0)) == iachar("|"), what // " ends there")
    end subroutine one

    function text(points) result(s)
        integer, intent(in) :: points(:)
        character(len=:), allocatable :: s
        integer :: j
        s = ""
        do j = 1, size(points)
            s = s // utf8_encode(points(j))
        end do
    end function text

    function row(r) result(s)
        integer, intent(in) :: r
        character(len=:), allocatable :: s
        integer :: c, line
        s = ""
        line = vt_line(vt, r)
        do c = 1, vt%cols
            if (vt%alt .and. r >= 0) then
                s = s // achar(min(127, int(vt%acp(c, line))))
            else
                s = s // achar(min(127, int(vt%cp(c, line))))
            end if
        end do
        s = trim(s)
    end function row

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            print *, "FAIL: ", what
            failures = failures + 1
        end if
    end subroutine check

end program test_vt
