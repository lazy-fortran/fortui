module fortui_icon_theme
    !! Icons of an installed icon theme by their freedesktop names, found as
    !! the Icon Theme Specification says: the theme's index.theme lists its
    !! directories with their sizes, a theme inherits from others and from
    !! hicolor, and themes lie in ~/.icons, $XDG_DATA_HOME/icons,
    !! $XDG_DATA_DIRS/icons, /opt/fortos/icons and /usr/share/pixmaps (on macOS also in
    !! ~/Library/Application Support/fortui/icons).
    !!
    !! PNG icons keep their colours and are drawn at a size the theme has,
    !! scaled only by whole factors. SVG icons of one colour (Fluent System
    !! Icons) become coverage masks at the size asked for, tinted by the host.
    use iso_fortran_env, only: int8, real64
    use fortui_files, only: file_read, file_is_readable, file_is_directory, file_join, file_home
    use fortimg, only: image_t, png_decode, image_convert, IMG_OK
    use fortfont_tt_outlines, only: tt_vertex_t, TT_VMOVE, TT_VLINE, TT_VCUBIC
    use fortfont_tt_curves, only: tt_point_t, tt_flatten_curves
    use fortfont_tt_rasterizer, only: tt_rasterize
    implicit none
    private

    public :: icon_art_t, icon_theme_lookup, icon_theme_art, icon_svg_mask

    type :: icon_art_t
        !! Pixels of an icon: RGBA, or with `mask` white with the coverage as
        !! alpha, for the host to tint.
        integer :: width = 0, height = 0
        logical :: mask = .false.
        integer(int8), allocatable :: rgba(:, :, :)
    end type icon_art_t

    integer, parameter :: DIR_FIXED = 0, DIR_SCALABLE = 1, DIR_THRESHOLD = 2
    integer, parameter :: UNKNOWN = 0, THERE = 1, MISSING = 2

    type :: dir_t
        character(len=:), allocatable :: path
        integer :: size = 0, min_size = 0, max_size = 0, threshold = 2, kind = DIR_THRESHOLD
        !! Of each root of the theme, whether it has this directory. Asked once.
        integer, allocatable :: there(:)
    end type dir_t

    type :: ini_t
        !! An index.theme: line k is text(first(k):last(k)), trimmed; section
        !! s starts at line header(s); hint is where the last one was found.
        character(len=:), allocatable :: text
        integer, allocatable :: first(:), last(:), header(:)
        integer :: lines = 0, sections = 0, hint = 0
    end type ini_t

    type :: theme_t
        character(len=:), allocatable :: name, inherits
        type(dir_t), allocatable :: dirs(:)
        !! Base directories in which the theme has a folder.
        character(len=256), allocatable :: roots(:)
        logical :: found = .false.
    end type theme_t

    type(theme_t), allocatable, save :: themes(:)
    integer, save :: n_themes = 0

    ! Lookups done, as hosts ask for the same icons every frame.
    type :: found_t
        character(len=:), allocatable :: key, path
        integer :: drawn = 0
    end type found_t
    type(found_t), allocatable, save :: found(:)
    integer, save :: n_found = 0

contains

    function icon_theme_lookup(theme, name, px, drawn) result(path)
        !! The file of icon `name` in `theme` (or a theme it inherits) best for
        !! `px` pixels, and the size it is drawn at (`px` for a scalable one);
        !! empty when no theme has it.
        character(*), intent(in) :: theme, name
        integer, intent(in) :: px
        integer, intent(out) :: drawn
        character(len=:), allocatable :: path
        character(len=:), allocatable :: chain(:), key
        type(found_t), allocatable :: grown(:)
        integer :: k
        key = theme // '/' // name // '/' // char_of(px)
        do k = n_found, 1, -1
            if (found(k)%key == key) then
                path = found(k)%path
                drawn = found(k)%drawn
                return
            end if
        end do
        path = ''
        drawn = 0
        call theme_chain(theme, chain)
        do k = 1, size(chain)
            path = in_theme(theme_index(trim(chain(k))), name, px, drawn)
            if (len(path) > 0) exit
        end do
        if (.not. allocated(found)) allocate (found(64))
        if (n_found == size(found)) then
            allocate (grown(2 * size(found)))
            grown(1:n_found) = found(1:n_found)
            call move_alloc(grown, found)
        end if
        n_found = n_found + 1
        found(n_found) = found_t(key=key, path=path, drawn=drawn)
    end function icon_theme_lookup

    function char_of(n) result(s)
        integer, intent(in) :: n
        character(len=:), allocatable :: s
        character(len=12) :: b
        write (b, '(i0)') n
        s = trim(b)
    end function char_of

    subroutine icon_theme_art(theme, name, px, art, ok)
        !! Icon `name` of `theme` for `px` pixels: a PNG at the largest size the
        !! theme has that fits, times the whole factor that still fits; an SVG
        !! as coverage at `px`.
        character(*), intent(in) :: theme, name
        integer, intent(in) :: px
        type(icon_art_t), intent(out) :: art
        logical, intent(out) :: ok
        character(len=:), allocatable :: path, message
        integer(int8), allocatable :: bytes(:)
        type(image_t) :: img
        integer :: drawn, status, f, x, y
        ok = .false.
        path = icon_theme_lookup(theme, name, px, drawn)
        if (len(path) == 0) return
        call file_read(path, bytes, message)
        if (len(message) > 0 .or. size(bytes) == 0) return
        if (ends_with(path, '.svg')) then
            call icon_svg_mask(transfer(bytes, repeat(' ', size(bytes))), px, art, ok)
            return
        end if
        call png_decode(bytes, img, status)
        if (status /= IMG_OK .or. img%width == 0) return
        call image_convert(img, 4)
        f = max(1, px / max(img%width, img%height))
        art%width = f * img%width
        art%height = f * img%height
        allocate (art%rgba(4, art%width, art%height))
        do y = 1, art%height
            do x = 1, art%width
                art%rgba(:, x, y) = img%pixels(:, (x - 1) / f + 1, (y - 1) / f + 1)
            end do
        end do
        ok = .true.
    end subroutine icon_theme_art

    subroutine icon_svg_mask(svg, px, art, ok)
        !! The filled paths of an SVG of one colour as coverage of `px` x `px`
        !! pixels (its viewBox scaled to fit).
        character(*), intent(in) :: svg
        integer, intent(in) :: px
        type(icon_art_t), intent(out) :: art
        logical, intent(out) :: ok
        type(tt_vertex_t), allocatable :: v(:)
        type(tt_point_t), allocatable :: pts(:)
        integer, allocatable :: wcount(:)
        integer(int8), allocatable :: buf(:)
        integer :: nv, nw, at, k
        real :: box(4), unit
        character(len=:), allocatable :: d
        ok = .false.
        if (px < 1) return
        box = [0.0, 0.0, 24.0, 24.0]
        call view_box(svg, box)
        ! vertices are integers: SVG units times `unit` keep a 1/256 px grid
        unit = 256.0
        allocate (v(64))
        nv = 0
        at = 1
        do while (next_path(svg, at, d))
            call path_vertices(d, box, unit, v, nv)
        end do
        if (nv == 0) return
        call tt_flatten_curves(v, nv, 0.02_real64 * unit * max(box(3), box(4)) / px, pts, wcount, nw)
        allocate (buf(px * px))
        buf = 0
        call tt_rasterize(buf, px, px, px, pts, wcount, nw, &
            real(px, real64) / (unit * max(box(3), box(4))), real(px, real64) / (unit * max(box(3), box(4))), &
            0.0_real64, 0.0_real64, 0, 0, .false.)
        art%width = px
        art%height = px
        art%mask = .true.
        allocate (art%rgba(4, px, px))
        art%rgba(1:3, :, :) = -1_int8
        do k = 1, px * px
            art%rgba(4, mod(k - 1, px) + 1, (k - 1) / px + 1) = buf(k)
        end do
        ok = .true.
    end subroutine icon_svg_mask

    ! --- themes --------------------------------------------------------------------

    subroutine theme_chain(theme, chain)
        !! `theme`, the themes it inherits from (depth first), then hicolor.
        character(*), intent(in) :: theme
        character(len=:), allocatable, intent(out) :: chain(:)
        character(len=64) :: list(16)
        integer :: n, k, t
        n = 0
        call visit(theme)
        if (.not. any(list(1:n) == 'hicolor')) call visit('hicolor')
        allocate (character(len=64) :: chain(n))
        chain = list(1:n)
    contains
        recursive subroutine visit(name)
            character(*), intent(in) :: name
            character(len=:), allocatable :: rest, one
            integer :: c
            if (n >= size(list) .or. len_trim(name) == 0) return
            if (any(list(1:n) == name)) return
            n = n + 1
            list(n) = name
            t = theme_index(name)
            if (.not. allocated(themes(t)%inherits)) return
            rest = themes(t)%inherits
            do while (len_trim(rest) > 0)
                c = index(rest, ',')
                if (c == 0) then
                    one = trim(adjustl(rest))
                    rest = ''
                else
                    one = trim(adjustl(rest(:c - 1)))
                    rest = rest(c + 1:)
                end if
                call visit(one)
            end do
        end subroutine visit
    end subroutine theme_chain

    integer function theme_index(name) result(t)
        !! The theme `name`, read on first use.
        character(*), intent(in) :: name
        type(theme_t), allocatable :: grown(:)
        do t = 1, n_themes
            if (themes(t)%name == name) return
        end do
        if (.not. allocated(themes)) allocate (themes(8))
        if (n_themes == size(themes)) then
            allocate (grown(2 * size(themes)))
            grown(1:n_themes) = themes(1:n_themes)
            call move_alloc(grown, themes)
        end if
        n_themes = n_themes + 1
        t = n_themes
        themes(t)%name = name
        call read_theme(themes(t))
    end function theme_index

    subroutine read_theme(th)
        type(theme_t), intent(inout) :: th
        character(len=256), allocatable :: bases(:)
        character(len=:), allocatable :: text, message, dirs, one, section
        integer(int8), allocatable :: bytes(:)
        type(ini_t) :: ini
        integer :: k, n, c
        call base_dirs(bases)
        allocate (th%roots(size(bases)))
        n = 0
        do k = 1, size(bases)
            if (file_is_directory(file_join(trim(bases(k)), th%name))) then
                n = n + 1
                th%roots(n) = file_join(trim(bases(k)), th%name)
            end if
        end do
        th%roots = th%roots(1:n)
        allocate (th%dirs(0))
        do k = 1, n
            if (.not. file_is_readable(file_join(trim(th%roots(k)), 'index.theme'))) cycle
            call file_read(file_join(trim(th%roots(k)), 'index.theme'), bytes, message)
            if (len(message) > 0) cycle
            text = transfer(bytes, repeat(' ', size(bytes)))
            call ini_parse(text, ini)
            th%found = .true.
            th%inherits = entry(ini, 'Icon Theme', 'Inherits')
            dirs = entry(ini, 'Icon Theme', 'Directories') // ',' // &
                entry(ini, 'Icon Theme', 'ScaledDirectories')
            do while (len_trim(dirs) > 0)
                c = index(dirs, ',')
                if (c == 0) c = len(dirs) + 1
                one = trim(adjustl(dirs(:c - 1)))
                dirs = dirs(min(c + 1, len(dirs) + 1):)
                if (len(one) == 0) cycle
                section = one
                if (len(entry(ini, section, 'Size')) == 0) cycle
                if (int_of(entry(ini, section, 'Scale'), 1) /= 1) cycle
                th%dirs = [th%dirs, dir_of(ini, section)]
            end do
            exit
        end do
    end subroutine read_theme

    function dir_of(ini, section) result(d)
        type(ini_t), intent(inout) :: ini
        character(*), intent(in) :: section
        type(dir_t) :: d
        character(len=:), allocatable :: kind
        d%path = section
        d%size = int_of(entry(ini, section, 'Size'), 0)
        d%min_size = int_of(entry(ini, section, 'MinSize'), d%size)
        d%max_size = int_of(entry(ini, section, 'MaxSize'), d%size)
        d%threshold = int_of(entry(ini, section, 'Threshold'), 2)
        kind = entry(ini, section, 'Type')
        if (kind == 'Fixed') then
            d%kind = DIR_FIXED
        else if (kind == 'Scalable') then
            d%kind = DIR_SCALABLE
        else
            d%kind = DIR_THRESHOLD
        end if
    end function dir_of

    function in_theme(t, name, px, drawn) result(path)
        !! The best file of `name` in theme `t`: an exact size, else a scalable
        !! one, else the largest that fits (drawn at a whole factor), else the
        !! smallest larger one. Few files are asked for, as each question costs
        !! time: first those of the exact size, and never one that is no better.
        integer, intent(in) :: t, px
        character(*), intent(in) :: name
        integer, intent(out) :: drawn
        character(len=:), allocatable :: path, folder, file
        integer :: k, r, e, rank, best_rank, turn
        character(len=4), parameter :: EXTS(2) = ['.png', '.svg']
        path = ''
        drawn = 0
        best_rank = huge(1)
        associate (th => themes(t))
            do turn = 1, 2
                do k = 1, size(th%dirs)
                    do e = 1, 2
                        rank = rank_of(th%dirs(k), px, e == 2)
                        if (rank >= best_rank .or. (turn == 1 .and. rank > 0)) cycle
                        do r = 1, size(th%roots)
                            if (.not. has_folder(th, k, r)) cycle
                            folder = file_join(trim(th%roots(r)), th%dirs(k)%path)
                            file = file_join(folder, name // EXTS(e))
                            if (.not. file_is_readable(file)) cycle
                            best_rank = rank
                            path = file
                            drawn = merge(px, th%dirs(k)%size, th%dirs(k)%kind == DIR_SCALABLE .or. e == 2)
                            exit
                        end do
                        if (best_rank == 0) return
                    end do
                end do
            end do
        end associate
    end function in_theme

    logical function has_folder(th, k, r)
        type(theme_t), intent(inout) :: th
        integer, intent(in) :: k, r
        if (.not. allocated(th%dirs(k)%there)) then
            allocate (th%dirs(k)%there(size(th%roots)))
            th%dirs(k)%there = UNKNOWN
        end if
        if (th%dirs(k)%there(r) == UNKNOWN) then
            th%dirs(k)%there(r) = merge(THERE, MISSING, &
                file_is_directory(file_join(trim(th%roots(r)), th%dirs(k)%path)))
        end if
        has_folder = th%dirs(k)%there(r) == THERE
    end function has_folder

    integer function rank_of(d, px, svg) result(rank)
        !! Smaller is better.
        type(dir_t), intent(in) :: d
        integer, intent(in) :: px
        logical, intent(in) :: svg
        ! SVGs are drawn in one colour (the Fluent set): a theme's own pixel
        ! sizes, even larger ones, win over its SVGs, which may have colours
        if (d%size == px .and. .not. svg) then
            rank = 0
        else if (.not. svg .and. d%size < px .and. d%size > 0) then
            ! the largest that fits at a whole factor
            rank = 1000 + (px - (px / d%size) * d%size)
        else if (svg) then
            rank = 200000
        else
            rank = 100000 + d%size - px
        end if
    end function rank_of

    subroutine base_dirs(bases)
        character(len=256), allocatable, intent(out) :: bases(:)
        character(len=4096) :: v
        character(len=:), allocatable :: rest, home
        integer :: st, c, n
        allocate (bases(32))
        n = 0
        home = file_home()
        call put(file_join(home, '.icons'))
        call get_environment_variable('XDG_DATA_HOME', v, status=st)
        if (st == 0 .and. len_trim(v) > 0) then
            call put(file_join(trim(v), 'icons'))
        else
            call put(file_join(home, '.local/share/icons'))
        end if
        call put(file_join(home, 'Library/Application Support/fortui/icons'))
        call get_environment_variable('XDG_DATA_DIRS', v, status=st)
        if (st /= 0 .or. len_trim(v) == 0) v = '/usr/local/share:/usr/share'
        rest = trim(v)
        do while (len(rest) > 0)
            c = index(rest, ':')
            if (c == 0) c = len(rest) + 1
            if (c > 1) call put(file_join(rest(:c - 1), 'icons'))
            rest = rest(min(c + 1, len(rest) + 1):)
        end do
        call put('/opt/fortos/icons')         ! the store of FortOS
        call put('/usr/share/pixmaps')
        bases = bases(1:n)
    contains
        subroutine put(p)
            character(*), intent(in) :: p
            if (n < size(bases) .and. len(p) <= len(bases)) then
                n = n + 1
                bases(n) = p
            end if
        end subroutine put
    end subroutine base_dirs

    subroutine ini_parse(text, ini)
        !! The lines of an ini text, trimmed, and where its sections start.
        character(*), intent(in) :: text
        type(ini_t), intent(out) :: ini
        integer :: at, eol, n, ns, a, b
        n = 0
        ns = 0
        allocate (ini%first(count_lines(text)), ini%last(count_lines(text)))
        allocate (ini%header(count(transfer(text, 'a', len(text)) == '[') + 1))
        ini%text = text
        at = 1
        do while (at <= len(text))
            eol = index(text(at:), achar(10))
            if (eol == 0) then
                eol = len(text) + 1
            else
                eol = at + eol - 1
            end if
            a = at
            b = eol - 1
            at = eol + 1
            do while (a <= b)
                if (text(a:a) /= ' ' .and. text(a:a) /= achar(9)) exit
                a = a + 1
            end do
            do while (b >= a)
                if (text(b:b) /= ' ' .and. text(b:b) /= achar(9) .and. text(b:b) /= achar(13)) exit
                b = b - 1
            end do
            if (b < a) cycle
            n = n + 1
            ini%first(n) = a
            ini%last(n) = b
            if (text(a:a) == '[' .and. ns < size(ini%header)) then
                ns = ns + 1
                ini%header(ns) = n
            end if
        end do
        ini%lines = n
        ini%sections = ns
    end subroutine ini_parse

    pure integer function count_lines(text) result(n)
        character(*), intent(in) :: text
        n = count(transfer(text, 'a', len(text)) == achar(10)) + 1
    end function count_lines

    function entry(ini, section, key) result(value)
        !! The value of `key` in [section] of a parsed ini text; empty when
        !! absent. Sections are looked for from the last one found, as an
        !! index lists them in the order of the file.
        type(ini_t), intent(inout) :: ini
        character(*), intent(in) :: section, key
        character(len=:), allocatable :: value
        integer :: j, s, k, last, eq
        value = ''
        do j = 0, ini%sections - 1
            s = modulo(ini%hint + j, ini%sections) + 1
            associate (h => ini%header(s))
                if (ini%last(h) - ini%first(h) + 1 /= len(section) + 2) cycle
                if (ini%text(ini%first(h) + 1:ini%last(h) - 1) /= section) cycle
                if (ini%text(ini%last(h):ini%last(h)) /= ']') cycle
            end associate
            ini%hint = s - 1
            last = ini%lines
            if (s < ini%sections) last = ini%header(s + 1) - 1
            do k = ini%header(s) + 1, last
                associate (line => ini%text(ini%first(k):ini%last(k)))
                    eq = index(line, '=')
                    if (eq < 2) cycle
                    if (trim(line(:eq - 1)) == key) then
                        value = trim(adjustl(line(eq + 1:)))
                        return
                    end if
                end associate
            end do
            return
        end do
    end function entry

    integer function int_of(s, default) result(v)
        character(*), intent(in) :: s
        integer, intent(in) :: default
        integer :: st
        v = default
        if (len_trim(s) == 0) return
        read (s, *, iostat=st) v
        if (st /= 0) v = default
    end function int_of

    logical function ends_with(s, tail)
        character(*), intent(in) :: s, tail
        ends_with = len(s) >= len(tail)
        if (ends_with) ends_with = s(len(s) - len(tail) + 1:) == tail
    end function ends_with

    ! --- SVG paths --------------------------------------------------------------------

    subroutine view_box(svg, box)
        character(*), intent(in) :: svg
        real, intent(inout) :: box(4)
        integer :: a, b, st
        a = index(svg, 'viewBox="')
        if (a == 0) return
        a = a + 9
        b = index(svg(a:), '"')
        if (b == 0) return
        read (svg(a:a + b - 2), *, iostat=st) box
        if (st /= 0 .or. box(3) <= 0.0 .or. box(4) <= 0.0) box = [0.0, 0.0, 24.0, 24.0]
    end subroutine view_box

    logical function next_path(svg, at, d) result(found)
        !! The d attribute of the next <path> from `at`, if there is one.
        character(*), intent(in) :: svg
        integer, intent(inout) :: at
        character(len=:), allocatable, intent(out) :: d
        integer :: p, a, b
        found = .false.
        if (at > len(svg)) return
        p = index(svg(at:), '<path')
        if (p == 0) return
        p = at + p - 1
        a = index(svg(p:), ' d="')
        if (a == 0) return
        a = p + a + 3
        b = index(svg(a:), '"')
        if (b == 0) return
        d = svg(a:a + b - 2)
        at = a + b
        found = .true.
    end function next_path

    subroutine path_vertices(d, box, unit, v, nv)
        !! Vertices of SVG path data `d`; arcs become cubic curves.
        character(*), intent(in) :: d
        real, intent(in) :: box(4), unit
        type(tt_vertex_t), allocatable, intent(inout) :: v(:)
        integer, intent(inout) :: nv
        character :: op, last
        integer :: at
        real :: x, y, sx, sy, cx, cy, q(7), x1, y1, x2, y2
        logical :: rel
        at = 1
        x = 0.0
        y = 0.0
        sx = 0.0
        sy = 0.0
        cx = 0.0
        cy = 0.0
        op = ' '
        last = ' '
        do
            call skip(d, at)
            if (at > len(d)) exit
            if (verify(d(at:at), 'MmLlHhVvCcSsQqTtAaZz') == 0) then
                op = d(at:at)
                at = at + 1
            else if (op == 'M') then
                op = 'L'
            else if (op == 'm') then
                op = 'l'
            else if (op == ' ' .or. op == 'Z' .or. op == 'z') then
                exit
            end if
            rel = op >= 'a' .and. op <= 'z'
            select case (op)
            case ('M', 'm')
                if (.not. numbers(2)) exit
                if (rel) q(1:2) = q(1:2) + [x, y]
                x = q(1)
                y = q(2)
                sx = x
                sy = y
                call put(TT_VMOVE, x, y)
            case ('L', 'l')
                if (.not. numbers(2)) exit
                if (rel) q(1:2) = q(1:2) + [x, y]
                x = q(1)
                y = q(2)
                call put(TT_VLINE, x, y)
            case ('H', 'h')
                if (.not. numbers(1)) exit
                x = merge(x + q(1), q(1), rel)
                call put(TT_VLINE, x, y)
            case ('V', 'v')
                if (.not. numbers(1)) exit
                y = merge(y + q(1), q(1), rel)
                call put(TT_VLINE, x, y)
            case ('C', 'c')
                if (.not. numbers(6)) exit
                if (rel) q(1:6) = q(1:6) + [x, y, x, y, x, y]
                call cubic(q(1), q(2), q(3), q(4), q(5), q(6))
            case ('S', 's')
                if (.not. numbers(4)) exit
                if (rel) q(1:4) = q(1:4) + [x, y, x, y]
                if (verify(last, 'CcSs') == 0) then
                    x1 = 2.0 * x - cx
                    y1 = 2.0 * y - cy
                else
                    x1 = x
                    y1 = y
                end if
                call cubic(x1, y1, q(1), q(2), q(3), q(4))
            case ('Q', 'q')
                if (.not. numbers(4)) exit
                if (rel) q(1:4) = q(1:4) + [x, y, x, y]
                call quad(q(1), q(2), q(3), q(4))
            case ('T', 't')
                if (.not. numbers(2)) exit
                if (rel) q(1:2) = q(1:2) + [x, y]
                if (verify(last, 'QqTt') == 0) then
                    x1 = 2.0 * x - cx
                    y1 = 2.0 * y - cy
                else
                    x1 = x
                    y1 = y
                end if
                call quad(x1, y1, q(1), q(2))
            case ('A', 'a')
                if (.not. numbers(7)) exit
                if (rel) q(6:7) = q(6:7) + [x, y]
                call arc(q(1), q(2), q(3), q(4) /= 0.0, q(5) /= 0.0, q(6), q(7))
            case ('Z', 'z')
                call put(TT_VLINE, sx, sy)
                x = sx
                y = sy
            end select
            last = op
        end do

    contains

        logical function numbers(n)
            integer, intent(in) :: n
            integer :: k
            numbers = .false.
            do k = 1, n
                if (.not. number(d, at, q(k))) return
            end do
            numbers = .true.
        end function numbers

        subroutine cubic(ax, ay, bx, by, ex, ey)
            real, intent(in) :: ax, ay, bx, by, ex, ey
            call grow()
            nv = nv + 1
            v(nv)%vtype = TT_VCUBIC
            v(nv)%x = vx(ex)
            v(nv)%y = vy(ey)
            v(nv)%cx = vx(ax)
            v(nv)%cy = vy(ay)
            v(nv)%cx1 = vx(bx)
            v(nv)%cy1 = vy(by)
            cx = bx
            cy = by
            x = ex
            y = ey
        end subroutine cubic

        subroutine quad(ax, ay, ex, ey)
            real, intent(in) :: ax, ay, ex, ey
            call cubic(x + 2.0 / 3.0 * (ax - x), y + 2.0 / 3.0 * (ay - y), &
                ex + 2.0 / 3.0 * (ax - ex), ey + 2.0 / 3.0 * (ay - ey), ex, ey)
            cx = ax
            cy = ay
        end subroutine quad

        subroutine arc(rx_in, ry_in, angle, large, sweep, ex, ey)
            !! SVG's endpoint arc as cubic curves of at most a quarter turn.
            real, intent(in) :: rx_in, ry_in, angle, ex, ey
            logical, intent(in) :: large, sweep
            real, parameter :: PI = 3.14159265
            real :: rx, ry, cs, sn, dx, dy, x1p, y1p, lam, f, cxp, cyp, ccx, ccy
            real :: t1, dt, t, a, e1x, e1y, e2x, e2y, d1x, d1y, d2x, d2y, ux, uy, vx_, vy_
            integer :: segs, k
            rx = abs(rx_in)
            ry = abs(ry_in)
            if (rx == 0.0 .or. ry == 0.0 .or. (ex == x .and. ey == y)) then
                call put(TT_VLINE, ex, ey)
                x = ex
                y = ey
                return
            end if
            cs = cos(angle * PI / 180.0)
            sn = sin(angle * PI / 180.0)
            dx = 0.5 * (x - ex)
            dy = 0.5 * (y - ey)
            x1p = cs * dx + sn * dy
            y1p = -sn * dx + cs * dy
            lam = (x1p / rx)**2 + (y1p / ry)**2
            if (lam > 1.0) then
                rx = rx * sqrt(lam)
                ry = ry * sqrt(lam)
            end if
            f = sqrt(max(0.0, (rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p) / &
                (rx * rx * y1p * y1p + ry * ry * x1p * x1p)))
            if (large .eqv. sweep) f = -f
            cxp = f * rx * y1p / ry
            cyp = -f * ry * x1p / rx
            ccx = cs * cxp - sn * cyp + 0.5 * (x + ex)
            ccy = sn * cxp + cs * cyp + 0.5 * (y + ey)
            ux = (x1p - cxp) / rx
            uy = (y1p - cyp) / ry
            vx_ = (-x1p - cxp) / rx
            vy_ = (-y1p - cyp) / ry
            t1 = atan2(uy, ux)
            dt = atan2(vy_, vx_) - t1
            if (sweep .and. dt < 0.0) dt = dt + 2.0 * PI
            if (.not. sweep .and. dt > 0.0) dt = dt - 2.0 * PI
            segs = max(1, ceiling(abs(dt) / (0.5 * PI) - 1e-4))
            a = 4.0 / 3.0 * tan(dt / (4.0 * segs))
            t = t1
            do k = 1, segs
                e1x = cos(t)
                e1y = sin(t)
                e2x = cos(t + dt / segs)
                e2y = sin(t + dt / segs)
                d1x = e1x - a * e1y
                d1y = e1y + a * e1x
                d2x = e2x + a * e2y
                d2y = e2y - a * e2x
                call cubic(ccx + rx * cs * d1x - ry * sn * d1y, ccy + rx * sn * d1x + ry * cs * d1y, &
                    ccx + rx * cs * d2x - ry * sn * d2y, ccy + rx * sn * d2x + ry * cs * d2y, &
                    merge(ex, ccx + rx * cs * e2x - ry * sn * e2y, k == segs), &
                    merge(ey, ccy + rx * sn * e2x + ry * cs * e2y, k == segs))
                t = t + dt / segs
            end do
        end subroutine arc

        subroutine put(kind, px_, py_)
            integer, intent(in) :: kind
            real, intent(in) :: px_, py_
            call grow()
            nv = nv + 1
            v(nv)%vtype = kind
            v(nv)%x = vx(px_)
            v(nv)%y = vy(py_)
            v(nv)%cx = 0
            v(nv)%cy = 0
            cx = px_
            cy = py_
        end subroutine put

        integer function vx(a)
            real, intent(in) :: a
            vx = nint((a - box(1)) * unit)
        end function vx

        integer function vy(a)
            real, intent(in) :: a
            vy = nint((a - box(2)) * unit)
        end function vy

        subroutine grow()
            type(tt_vertex_t), allocatable :: more(:)
            if (nv < size(v)) return
            allocate (more(2 * size(v)))
            more(1:nv) = v(1:nv)
            call move_alloc(more, v)
        end subroutine grow

    end subroutine path_vertices

    subroutine skip(d, at)
        character(*), intent(in) :: d
        integer, intent(inout) :: at
        do while (at <= len(d))
            if (index(' ,' // achar(9) // achar(10) // achar(13), d(at:at)) == 0) exit
            at = at + 1
        end do
    end subroutine skip

    logical function number(d, at, value)
        !! The number at `at` (SVG's compact forms: "1.5.5", "-1-2", "1e-3").
        character(*), intent(in) :: d
        integer, intent(inout) :: at
        real, intent(out) :: value
        integer :: b, st
        logical :: dot, digits
        number = .false.
        value = 0.0
        call skip(d, at)
        if (at > len(d)) return
        b = at
        if (d(b:b) == '-' .or. d(b:b) == '+') b = b + 1
        dot = .false.
        digits = .false.
        do while (b <= len(d))
            if (d(b:b) >= '0' .and. d(b:b) <= '9') then
                digits = .true.
            else if (d(b:b) == '.' .and. .not. dot) then
                dot = .true.
            else
                exit
            end if
            b = b + 1
        end do
        if (.not. digits) return
        if (b <= len(d)) then
            if (d(b:b) == 'e' .or. d(b:b) == 'E') then
                b = b + 1
                if (b <= len(d)) then
                    if (d(b:b) == '-' .or. d(b:b) == '+') b = b + 1
                end if
                do while (b <= len(d))
                    if (d(b:b) < '0' .or. d(b:b) > '9') exit
                    b = b + 1
                end do
            end if
        end if
        read (d(at:b - 1), *, iostat=st) value
        if (st /= 0) return
        at = b
        number = .true.
    end function number

end module fortui_icon_theme
