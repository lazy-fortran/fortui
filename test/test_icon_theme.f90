program test_icon_theme
    !! Icon themes found as the freedesktop Icon Theme Specification says, in
    !! themes this test writes: sizes, whole-factor scaling, inheritance; and
    !! SVG paths filled as coverage, checked against their areas.
    use iso_c_binding
    use iso_fortran_env, only: int8
    use fortimg, only: image_t, png_encode
    use fortui_files, only: file_write, file_make_dirs, file_join
    use fortui_icon_theme, only: icon_art_t, icon_theme_art, icon_svg_mask
    use fortui_icon_sets, only: icon_set_t, icon_file_t
    use fortui_icon_fetch, only: icon_set_install
    use fortstd_hash, only: sha256_bytes
    implicit none

    interface
        integer(c_int) function setenv(name, value, overwrite) &
#ifdef _WIN32
                bind(C, name="fortui_test_setenv")
#else
            bind(C, name="setenv")
#endif
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*), value(*)
            integer(c_int), value :: overwrite
        end function
    end interface

    integer :: failures = 0
    character(len=:), allocatable :: root
    character(len=4096) :: tmp
    integer :: st
    type(icon_art_t) :: art
    logical :: ok

    call get_environment_variable('TMPDIR', tmp, status=st)
    if (st /= 0 .or. len_trim(tmp) == 0) tmp = '/tmp'
    root = file_join(trim(tmp), 'fortui-icon-theme-test')
    call write_theme()
    if (setenv('XDG_DATA_HOME' // c_null_char, root // c_null_char, 1_c_int) /= 0) error stop 'setenv'

    call icon_theme_art('TestClassic', 'edit-copy', 16, art, ok)
    call check(ok .and. art%width == 16 .and. .not. art%mask .and. colour(art) == 1, &
        'an icon of the exact size, in its colours')
    call icon_theme_art('TestClassic', 'edit-copy', 32, art, ok)
    call check(ok .and. art%width == 32 .and. colour(art) == 3, 'a larger size the theme has is taken')
    call icon_theme_art('TestClassic', 'edit-copy', 24, art, ok)
    call check(ok .and. art%width == 16 .and. colour(art) == 1, &
        'between sizes, the largest that fits, unscaled')
    call icon_theme_art('TestClassic', 'edit-cut', 32, art, ok)
    call check(ok .and. art%width == 32 .and. colour(art) == 2, &
        'an icon of an inherited theme, scaled by a whole factor')
    call icon_theme_art('TestClassic', 'no-such-icon', 16, art, ok)
    call check(.not. ok, 'an icon no theme has is not found')

    ! a 16 x 16 square with an 8 x 8 hole wound the other way, at 1 px per unit
    call icon_svg_mask('<svg viewBox="0 0 20 20"><path d="M2 2H18V18H2Z M6 6V14H14V6Z" ' // &
        'fill="#212121"/></svg>', 20, art, ok)
    call check(ok .and. art%mask .and. alpha(art, 4, 4) == 255 .and. alpha(art, 11, 11) == 0 .and. &
        alpha(art, 1, 1) == 0, 'a filled path with a hole')
    call check(abs(area(art) - 192.0) < 0.5, 'the filled area is 16^2 - 8^2 pixels')
    ! a circle of radius 8 from two arcs, area 64 pi
    call icon_svg_mask('<svg viewBox="0 0 20 20"><path d="M10 2A8 8 0 1 1 10 18A8 8 0 1 1 10 2Z"/>' // &
        '</svg>', 20, art, ok)
    call check(ok .and. alpha(art, 10, 10) == 255 .and. alpha(art, 1, 1) == 0, 'arcs fill a circle')
    call check(abs(area(art) - 64.0 * acos(-1.0)) < 1.5, 'the circle has the area 64 pi')
    ! the same in relative commands with implicit repeats, scaled to 40 px
    call icon_svg_mask('<svg viewBox="0 0 20 20"><path d="m2 2h16v16h-16z"/></svg>', 40, art, ok)
    call check(ok .and. abs(area(art) - 1024.0) < 0.5, 'relative commands, scaled to the size asked for')

    call test_install()

    if (failures > 0) error stop 1
    print '(a)', 'test_icon_theme: all passed'

contains

    subroutine test_install()
        !! A set of two files installs as a theme the lookup finds; a file
        !! changed after pinning is refused.
        type(icon_set_t) :: set
        character(len=:), allocatable :: from, dest, message, a, b
        integer(int8), allocatable :: bytes(:)
        logical :: made
        a = '<svg viewBox="0 0 20 20"><path d="M2 2H18V18H2Z"/></svg>'
        b = '<svg viewBox="0 0 20 20"><path d="M10 2A8 8 0 1 1 10 18A8 8 0 1 1 10 2Z"/></svg>'
        from = file_join(root, 'downloads')
        dest = file_join(root, 'icons')
        made = file_make_dirs(from)
        call file_write(file_join(from, '1'), bytes_of(a), message)
        call file_write(file_join(from, '2'), bytes_of(b), message)
        call file_write(file_join(from, '3'), bytes_of('MIT License'), message)
        set%theme = 'TestFluent'
        set%repo = 'example/icons'
        set%commit = '0123'
        set%licence = 'MIT'
        set%licence_path = 'LICENSE'
        set%scalable = .true.
        set%files = [icon_file_t(name='list-add', folder='20x20/actions', path='a/add.svg', size=20), &
            icon_file_t(name='media-record', folder='20x20/actions', path='b/record.svg', size=20)]
        set%sha256 = sha256_bytes(transfer(a // b, ['x'], len(a // b)), len(a // b))
        call icon_set_install(set, from, dest, message)
        call check(len(message) == 0, 'a set whose files have its SHA-256 installs: ' // message)
        call icon_theme_art('TestFluent', 'media-record', 40, art, ok)
        call check(ok .and. art%mask .and. art%width == 40, 'an installed set is found as a theme')
        call file_write(file_join(from, '2'), bytes_of(b // ' '), message)
        set%theme = 'TestTampered'
        call icon_set_install(set, from, dest, message)
        call check(index(message, 'SHA-256') > 0, 'a file that differs from the pinned one is refused')
        call file_write(file_join(from, '2'), bytes_of('other.svg'), message)
        set%sha256 = sha256_bytes(transfer(a // 'other.svg', ['x'], len(a) + 9), len(a) + 9)
        call icon_set_install(set, from, dest, message)
        call check(index(message, 'b/record.svg') > 0, 'a link in place of an icon is refused: ' // message)
        bytes = bytes_of('')
    end subroutine test_install

    subroutine write_theme()
        character(len=:), allocatable :: message
        logical :: made
        made = file_make_dirs(file_join(root, 'icons/TestClassic/16/actions'))
        made = file_make_dirs(file_join(root, 'icons/TestClassic/32/actions'))
        made = file_make_dirs(file_join(root, 'icons/TestBase/16x16/actions'))
        call file_write(file_join(root, 'icons/TestClassic/index.theme'), bytes_of( &
            '[Icon Theme]' // achar(10) // 'Name=TestClassic' // achar(10) // &
            'Inherits=TestBase' // achar(10) // 'Directories=16/actions,32/actions' // achar(10) // &
            achar(10) // '[16/actions]' // achar(10) // 'Size=16' // achar(10) // 'Type=Fixed' // &
            achar(10) // achar(10) // '[32/actions]' // achar(10) // 'Size=32' // achar(10) // &
            'Type=Fixed' // achar(10)), message)
        call file_write(file_join(root, 'icons/TestBase/index.theme'), bytes_of( &
            '[Icon Theme]' // achar(10) // 'Name=TestBase' // achar(10) // &
            'Directories=16x16/actions' // achar(10) // '[16x16/actions]' // achar(10) // &
            'Size=16' // achar(10)), message)
        call write_png(file_join(root, 'icons/TestClassic/16/actions/edit-copy.png'), 16, 1)
        call write_png(file_join(root, 'icons/TestClassic/32/actions/edit-copy.png'), 32, 3)
        call write_png(file_join(root, 'icons/TestBase/16x16/actions/edit-cut.png'), 16, 2)
    end subroutine write_theme

    subroutine write_png(path, n, channel)
        !! An opaque square of n pixels, full in `channel` (1 red, 2 green, 3 blue).
        character(*), intent(in) :: path
        integer, intent(in) :: n, channel
        type(image_t) :: img
        integer(int8), allocatable :: bytes(:)
        character(len=:), allocatable :: message
        img%width = n
        img%height = n
        img%channels = 4
        allocate (img%pixels(4, n, n))
        img%pixels = 0_int8
        img%pixels(channel, :, :) = -1_int8
        img%pixels(4, :, :) = -1_int8
        call png_encode(img, bytes)
        call file_write(path, bytes, message)
    end subroutine write_png

    function bytes_of(s) result(b)
        character(*), intent(in) :: s
        integer(int8), allocatable :: b(:)
        b = transfer(s, 0_int8, len(s))
    end function bytes_of

    integer function colour(a)
        !! The full channel of the art's middle pixel (0: none).
        type(icon_art_t), intent(in) :: a
        integer :: k
        colour = 0
        do k = 1, 3
            if (iand(int(a%rgba(k, a%width / 2, a%height / 2)), 255) == 255) colour = k
        end do
    end function colour

    integer function alpha(a, x, y)
        type(icon_art_t), intent(in) :: a
        integer, intent(in) :: x, y
        alpha = iand(int(a%rgba(4, x, y)), 255)
    end function alpha

    real function area(a)
        !! Covered pixels, partial ones by their coverage.
        type(icon_art_t), intent(in) :: a
        area = sum(real(iand(int(a%rgba(4, :, :)), 255))) / 255.0
    end function area

    subroutine check(cond, what)
        logical, intent(in) :: cond
        character(*), intent(in) :: what
        if (.not. cond) then
            print '(a)', 'FAIL ' // what
            failures = failures + 1
        end if
    end subroutine check

end program test_icon_theme
