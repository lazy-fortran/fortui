module fortui_measure
    !! Widths and line metrics of text in any installed family, for
    !! applications that lay text out themselves (document pages). Results are
    !! in the units of `size` and do not depend on zoom or display scale, so a
    !! layout made once draws the same at every zoom. Fonts the system lacks
    !! are replaced by metric-compatible ones where they exist (Carlito for
    !! Calibri, Caladea for Cambria, Selawik for Segoe UI, Liberation for Arial
    !! and Times New Roman), else by the default
    !! sans-serif, serif or monospace family.
    use fortfont, only: font_t, font_open_file, font_advance26
    use fortui_fonts, only: font_lookup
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

contains

    function ui_font_substitute(family) result(sub)
        !! The installed family that stands in for `family`, metric-compatible
        !! where possible ("" when `family` itself is installed).
        character(*), intent(in) :: family
        character(len=:), allocatable :: sub
        select case (lower(trim(family)))
        case ("calibri", "calibri light", "aptos", "aptos display")
            sub = "Carlito"
        case ("cambria", "cambria math")
            sub = "Caladea"
        case ("segoe ui", "segoe ui light", "segoe ui semibold")
            sub = "Selawik"
        case ("arial", "helvetica", "tahoma", "verdana")
            sub = "Liberation Sans"
        case ("times new roman", "times", "georgia", "garamond", "book antiqua")
            sub = "Liberation Serif"
        case ("courier new", "courier", "consolas", "lucida console")
            sub = "Liberation Mono"
        case default
            sub = ""
        end select
    end function ui_font_substitute

    integer function face_of(family, bold, italic) result(k)
        !! The cached face, opened at the reference size on first use.
        character(*), intent(in) :: family
        logical, intent(in) :: bold, italic
        type(face_t), allocatable :: grown(:)
        character(len=:), allocatable :: path, style, sub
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
        call font_lookup(family, style, 0, path, index=idx)
        faces(k)%used = family
        if (len(path) == 0) then
            sub = ui_font_substitute(family)
            if (len(sub) > 0) then
                call font_lookup(sub, style, 0, path, index=idx)
                faces(k)%used = sub
            end if
            ! Selawik, Segoe UI's metric twin, may be missing too
            if (len(path) == 0 .and. sub == "Selawik") then
                sub = "Liberation Sans"
                call font_lookup(sub, style, 0, path, index=idx)
                faces(k)%used = sub
            end if
        end if
        if (len(path) == 0) then
            sub = generic(family)
            call font_lookup(sub, style, 0, path, index=idx)
            if (len(path) == 0) call font_lookup(sub, "", 0, path, index=idx)
            faces(k)%used = sub
        end if
        if (len(path) == 0) return
        faces(k)%path = path
        faces(k)%index = idx
        faces(k)%ok = font_open_file(faces(k)%font, path, REF_PX, idx)
    end function face_of

    function generic(family) result(g)
        !! "monospace" or "sans-serif" for a family name (serif families map
        !! to sans-serif when no serif default exists).
        character(*), intent(in) :: family
        character(len=:), allocatable :: g, f
        f = lower(family)
        if (index(f, "mono") > 0 .or. index(f, "courier") > 0 .or. index(f, "consol") > 0) then
            g = "monospace"
        else
            g = "sans-serif"
        end if
    end function generic

    real function ui_text_advance(family, bold, italic, size, text) result(w)
        !! Width of UTF-8 `text` at `size` (unhinted, fractional advances).
        character(*), intent(in) :: family, text
        logical, intent(in) :: bold, italic
        real, intent(in) :: size
        integer :: k, pos, cp, total
        k = face_of(family, bold, italic)
        w = 0.0
        if (.not. faces(k)%ok) then
            w = 0.5 * size * real(len(text))
            return
        end if
        total = 0
        pos = 1
        do while (pos <= len(text))
            cp = next_cp(text, pos)
            total = total + advance(k, cp)
        end do
        w = real(total) / 64.0 * size / real(REF_PX)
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
        ! with the line gap, as Word spaces single lines (Times New Roman and
        ! Arial at 1.15 times their size)
        height = max(real(faces(k)%font%line_skip), real(faces(k)%font%ascent - &
            faces(k)%font%descent)) * size / real(REF_PX)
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
