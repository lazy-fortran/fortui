program fortui_cli
    !! fortui icons fetch fluent|chicago95 [--dest DIR]: install an icon set
    !! as an icon theme in DIR (default: the user's icon folder).
    use fortui_icon_sets, only: icon_set_t, icon_set_named
    use fortui_icon_fetch, only: icon_set_fetch, icon_user_dir
    implicit none
    character(len=4096) :: arg
    character(len=:), allocatable :: words(:), dest, message
    type(icon_set_t) :: set
    integer :: k, n
    logical :: ok
    n = command_argument_count()
    allocate (character(len=4096) :: words(n))
    do k = 1, n
        call get_command_argument(k, arg)
        words(k) = arg
    end do
    dest = icon_user_dir()
    do k = 1, n - 1
        if (words(k) == '--dest') dest = trim(words(k + 1))
    end do
    if (n < 3) call usage()
    if (words(1) /= 'icons' .or. words(2) /= 'fetch') call usage()
    set = icon_set_named(trim(words(3)), ok)
    if (.not. ok) call usage()
    print '(a)', 'fetching ' // set%theme // ' (' // set%licence // ') from github.com/' // set%repo // &
        ' at ' // set%commit
    call icon_set_fetch(set, dest, message)
    if (len(message) > 0) then
        write (0, '(a)') 'fortui: ' // message
        error stop 1
    end if
    print '(a)', 'installed ' // set%theme // ' in ' // dest
contains
    subroutine usage()
        write (0, '(a)') 'usage: fortui icons fetch fluent|chicago95 [--dest DIR]'
        error stop 2
    end subroutine usage
end program fortui_cli
