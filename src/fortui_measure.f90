module fortui_measure
    !! Widths and line metrics of text in any installed family, for
    !! applications that lay text out themselves (document pages). Results are
    !! in the units of `size` and do not depend on zoom or display scale, so a
    !! layout made once draws the same at every zoom. Fonts the system lacks
    !! are replaced by metric-compatible ones where they exist (Carlito for
    !! Calibri, Caladea for Cambria, Selawik for Segoe UI, Liberation for Arial
    !! and Times New Roman), else by the default
    !! sans-serif, serif or monospace family.
    use fortfont, only: font_t, font_open_file, font_advance26, font_kerning_units
    use fortui_fonts, only: font_lookup
    use fortfont_find, only: font_substitutes, font_find_office
    implicit none
    private

    integer, parameter :: REF_PX = 256

    type :: face_t
        character(len=64) :: family = ""
        logical :: bold = .false., italic = .false., ok = .false.
        character(len=:), allocatable :: used
        ! the font file and its face in a collection
        character(len=:), allocatable :: path
        integer :: index = 0
        type(font_t) :: font
        ! Advances of code points 0..255 in 26.6 pixels at REF_PX.
        integer :: adv(0:255) = -1
    end type face_t

    type(face_t), allocatable, save :: faces(:)
    integer, save :: n_faces = 0

    public :: ui_text_advance, ui_font_metrics, ui_font_used, ui_font_substitute, ui_font_file
    public :: ui_font_east_asian

contains

    function ui_font_substitute(family) result(sub)
        !! The installed family that stands in for `family`, metric-compatible
        !! where possible ("" when there is none), by fortfont's office list.
        character(*), intent(in) :: family
        character(len=:), allocatable :: sub
        character(len=24), allocatable :: list(:)
        list = font_substitutes(family)
        sub = ""
        if (size(list) > 0) sub = trim(list(1))
    end function ui_font_substitute

    integer function face_of(family, bold, italic) result(k)
        !! The cached face, opened at the reference size on first use.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        type(face_t), allocatable :: grown(:)
        character(len=:), allocatable :: path, style, used
        integer :: idx
        if (.not. allocated(faces)) allocate (faces(16))
        do k = 1, n_faces
            if (faces(k)%family == family .and. (faces(k)%bold .eqv. bold) .and. &
                (faces(k)%italic .eqv. italic)) return
        end do
        if (n_faces == size(faces)) then
            allocate (grown(2 * n_faces))
            grown(1:n_faces) = faces(1:n_faces)
            call move_alloc(grown, faces)
        end if
        n_faces = n_faces + 1
        k = n_faces
        faces(k)%family = family
        faces(k)%bold = bold
        faces(k)%italic = italic
        style = trim(merge("Bold  ", "      ", bold) // " " // merge("Italic", "      ", italic))
        style = trim(adjustl(style))
        call font_find_office(family, style, path, idx, used)
        faces(k)%used = used
        if (len(path) == 0 .and. len(style) > 0) then
            ! the regular face where the asked style is missing everywhere
            call font_find_office(family, "", path, idx, used)
            faces(k)%used = used
        end if
        if (len(path) == 0) return
        faces(k)%path = path
        faces(k)%index = idx
        faces(k)%ok = font_open_file(faces(k)%font, path, REF_PX, idx)
    end function face_of

    real function ui_text_advance(family, bold, italic, size, text, kern) result(w)
        !! Width of UTF-8 `text` at `size` (unhinted, fractional advances),
        !! with `kern` the font's pair kerning.
        character(*), intent(in) :: family, text
        logical, intent(in) :: bold, italic
        real, intent(in) :: size
        logical, intent(in), optional :: kern
        integer :: k, pos, cp, total, prev, units
        logical :: kerned
        k = face_of(family, bold, italic)
        w = 0.0
        if (.not. faces(k)%ok) then
            w = 0.5 * size * real(len(text))
            return
        end if
        kerned = .false.
        if (present(kern)) kerned = kern
        total = 0
        units = 0
        prev = -1
        pos = 1
        do while (pos <= len(text))
            cp = next_cp(text, pos)
            total = total + advance(k, cp)
            if (kerned .and. prev >= 0) units = units + font_kerning_units(faces(k)%font, prev, cp)
            prev = cp
        end do
        w = real(total) / 64.0 * size / real(REF_PX) + &
            real(units) * size / real(max(1, faces(k)%font%sfnt%units_per_em))
    end function ui_text_advance

    integer function advance(k, cp) result(a)
        integer, intent(in) :: k, cp
        if (cp >= 0 .and. cp <= 255) then
            if (faces(k)%adv(cp) < 0) faces(k)%adv(cp) = font_advance26(faces(k)%font, cp, .true.)
            a = faces(k)%adv(cp)
        else
            a = font_advance26(faces(k)%font, cp, .true.)
        end if
    end function advance

    subroutine ui_font_metrics(family, bold, italic, size, ascent, descent, height)
        !! Ascent, descent and line height (ascent, descent and line gap) at `size`.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        real, intent(in) :: size
        real, intent(out) :: ascent, descent, height
        integer :: k
        k = face_of(family, bold, italic)
        if (.not. faces(k)%ok) then
            ascent = 0.8 * size
            descent = 0.2 * size
            height = 1.15 * size
            return
        end if
        ascent = real(faces(k)%font%ascent) * size / real(REF_PX)
        descent = real(abs(faces(k)%font%descent)) * size / real(REF_PX)
        ! Word and Windows put the baseline at the OS/2 Windows ascent, which
        ! for Calibri lies well below the hhea ascender
        if (faces(k)%font%sfnt%win_ascent > 0) &
            ascent = real(faces(k)%font%sfnt%win_ascent) * size / real(faces(k)%font%sfnt%units_per_em)
        ! with the line gap, as Word spaces single lines (Times New Roman and
        ! Arial at 1.15 times their size)
        height = max(real(faces(k)%font%line_skip), real(faces(k)%font%ascent - &
            faces(k)%font%descent)) * size / real(REF_PX)
        ! or Windows' ascent and descent where they are larger (Book Antiqua:
        ! 1.243 against 1.206 of the size, Word's lines are 1.25), unless the
        ! font asks for its typographic metrics (Aptos); a stand-in's Windows
        ! metrics are not the family's
        associate (s => faces(k)%font%sfnt)
            if (s%win_ascent + s%win_descent > 0 .and. .not. s%typo_metrics .and. &
                lower(faces(k)%used) == lower(family)) height = max(height, &
                real(s%win_ascent + s%win_descent) * size / real(max(1, s%units_per_em)))
        end associate
    end subroutine ui_font_metrics

    function ui_font_used(family, bold, italic) result(used)
        !! The family that actually draws `family` (itself or its substitute).
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        character(len=:), allocatable :: used
        integer :: k
        k = face_of(family, bold, italic)
        used = faces(k)%used
    end function ui_font_used

    logical function ui_font_east_asian(family, bold, italic, win_ascent, win_descent) result(yes)
        !! Whether the font that draws `family` serves a Chinese, Japanese or
        !! Korean code page, and its Windows ascent and descent in ems.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        real, intent(out), optional :: win_ascent, win_descent
        integer :: k, b
        k = face_of(family, bold, italic)
        yes = .false.
        if (present(win_ascent)) win_ascent = 0.0
        if (present(win_descent)) win_descent = 0.0
        if (.not. faces(k)%ok) return
        associate (s => faces(k)%font%sfnt)
            do b = 17, 21
                if (btest(s%code_pages, b)) yes = .true.
            end do
            if (present(win_ascent)) win_ascent = real(s%win_ascent) / real(max(1, s%units_per_em))
            if (present(win_descent)) win_descent = real(s%win_descent) / real(max(1, s%units_per_em))
        end associate
    end function ui_font_east_asian

    subroutine ui_font_file(family, bold, italic, path, index)
        !! The font file that measures and draws `family` and its face in a
        !! collection, for embedding it ("" when no font is installed).
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        character(len=:), allocatable, intent(out) :: path
        integer, intent(out) :: index
        integer :: k
        k = face_of(family, bold, italic)
        path = ""
        index = 0
        if (.not. faces(k)%ok) return
        path = faces(k)%path
        index = faces(k)%index
    end subroutine ui_font_file

    integer function next_cp(s, pos) result(cp)
        !! The code point at byte `pos` (U+FFFD for malformed bytes), advancing `pos`.
        character(*), intent(in) :: s
        integer, intent(inout) :: pos
        integer :: b, n, j
        b = iachar(s(pos:pos))
        if (b < 128) then
            cp = b
            n = 0
        else if (b >= 192 .and. b < 224) then
            cp = iand(b, 31)
            n = 1
        else if (b >= 224 .and. b < 240) then
            cp = iand(b, 15)
            n = 2
        else if (b >= 240 .and. b < 248) then
            cp = iand(b, 7)
            n = 3
        else
            pos = pos + 1
            cp = 65533
            return
        end if
        do j = 1, n
            if (pos + j > len(s)) then
                pos = len(s) + 1
                cp = 65533
                return
            end if
            cp = ior(ishft(cp, 6), iand(iachar(s(pos + j:pos + j)), 63))
        end do
        pos = pos + n + 1
    end function next_cp

    pure function lower(s) result(t)
        character(*), intent(in) :: s
        character(len=len(s)) :: t
        integer :: k, c
        t = s
        do k = 1, len(s)
            c = iachar(s(k:k))
            if (c >= 65 .and. c <= 90) t(k:k) = achar(c + 32)
        end do
    end function lower


end module fortui_measure
