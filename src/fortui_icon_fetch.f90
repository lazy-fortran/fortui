module fortui_icon_fetch
    !! Installing an icon set of fortui_icon_sets as a freedesktop icon theme:
    !! its files are downloaded at the pinned commit (with curl), checked
    !! against the set's SHA-256 and written with an index.theme and the
    !! licence beside them.
    use iso_fortran_env, only: int8
    use iso_c_binding, only: c_int, c_char, c_null_char
    use fortstd_hash, only: sha256_state_t, sha256_init, sha256_update, sha256_final
    use fortui_files, only: file_read, file_write, file_join, file_make_dirs
    use fortui_process, only: process_run
    use fortui_icon_sets, only: icon_set_t
    implicit none
    private

    public :: icon_set_fetch, icon_set_install, icon_user_dir

    ! Downloads per curl run, well within command-line limits.
    integer, parameter :: BATCH = 40

    interface
        integer(c_int) function rmdir(path) bind(C, name='rmdir')
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: path(*)
        end function rmdir
    end interface

contains

    function icon_user_dir() result(dir)
        !! Where a user's icon themes go: ~/.local/share/icons (on macOS
        !! ~/Library/Application Support/fortui/icons).
        character(len=:), allocatable :: dir
        character(len=4096) :: v
        integer :: st
        call get_environment_variable('XDG_DATA_HOME', v, status=st)
        if (st == 0 .and. len_trim(v) > 0) then
            dir = file_join(trim(v), 'icons')
            return
        end if
        call get_environment_variable('HOME', v, status=st)
#ifdef __APPLE__
        dir = file_join(trim(v), 'Library/Application Support/fortui/icons')
#else
        dir = file_join(trim(v), '.local/share/icons')
#endif
    end function icon_user_dir

    subroutine icon_set_fetch(set, dest, message)
        !! Download `set` into `dest`/<theme>; `message` is empty on success.
        type(icon_set_t), intent(in) :: set
        character(*), intent(in) :: dest
        character(len=:), allocatable, intent(out) :: message
        character(len=:), allocatable :: work, output, errors
        character(len=:), allocatable :: args(:)
        integer :: first, last, k, code, n
        work = file_join(temp_dir(), 'fortui-icons-' // set%theme)
        if (.not. file_make_dirs(work)) then
            message = 'cannot create ' // work
            return
        end if
        n = size(set%files)
        do first = 1, n + 1, BATCH
            last = min(n + 1, first + BATCH - 1)
            allocate (character(len=1024) :: args(4 + 2 * (last - first + 1)))
            args(1) = 'curl'
            args(2) = '-fsSL'
            args(3) = '--retry'
            args(4) = '3'
            do k = first, last
                ! the last download is the licence
                args(5 + 2 * (k - first)) = '-o' // file_join(work, num(k))
                if (k <= n) then
                    args(5 + 2 * (k - first) + 1) = url(set, set%files(k)%path)
                else
                    args(5 + 2 * (k - first) + 1) = url(set, set%licence_path)
                end if
            end do
            call process_run(args, output, code, errors=errors)
            deallocate (args)
            if (code /= 0) then
                message = 'download failed (curl exit ' // num(code) // '): ' // trim(errors)
                return
            end if
        end do
        call icon_set_install(set, work, dest, message)
        call clean(work, n + 1)
    end subroutine icon_set_fetch

    subroutine clean(work, n)
        !! Remove the downloads 1..n and their folder.
        character(*), intent(in) :: work
        integer, intent(in) :: n
        integer :: k, u, st
        do k = 1, n
            open (newunit=u, file=file_join(work, num(k)), status='old', iostat=st)
            if (st == 0) close (u, status='delete')
        end do
        st = rmdir(work // c_null_char)
    end subroutine clean

    function temp_dir() result(dir)
        character(len=:), allocatable :: dir
        character(len=4096) :: v
        integer :: st
        call get_environment_variable('TMPDIR', v, status=st)
        if (st /= 0 .or. len_trim(v) == 0) call get_environment_variable('TEMP', v, status=st)
        if (st /= 0 .or. len_trim(v) == 0) v = '/tmp'
        dir = trim(v)
    end function temp_dir

    subroutine icon_set_install(set, from, dest, message)
        !! Install `set` from the folder `from`, which holds its files as 1, 2,
        !! ... in the set's order and its licence as the next, into
        !! `dest`/<theme>, if their SHA-256 is the set's.
        type(icon_set_t), intent(in) :: set
        character(*), intent(in) :: from, dest
        character(len=:), allocatable, intent(out) :: message
        type(sha256_state_t) :: h
        integer(int8), allocatable :: bytes(:)
        character(len=:), allocatable :: root, folders, text, ext
        character(len=64) :: digest
        integer :: k, n
        n = size(set%files)
        call sha256_init(h)
        do k = 1, n
            call file_read(file_join(from, num(k)), bytes, message)
            if (len(message) > 0) return
            if (size(bytes) > 0) call sha256_update(h, transfer(bytes, ['x'], size(bytes)), size(bytes))
        end do
        digest = sha256_final(h)
        if (digest /= set%sha256) then
            message = set%theme // ': the downloaded files do not have the pinned SHA-256 (got ' // digest // ')'
            return
        end if
        root = file_join(dest, set%theme)
        folders = ''
        do k = 1, n
            associate (f => set%files(k))
                if (.not. file_make_dirs(file_join(root, f%folder))) then
                    message = 'cannot create ' // file_join(root, f%folder)
                    return
                end if
                call file_read(file_join(from, num(k)), bytes, message)
                if (len(message) > 0) return
                ext = f%path(index(f%path, '.', back=.true.):)
                call file_write(file_join(file_join(root, f%folder), f%name // ext), bytes, message)
                if (len(message) > 0) return
                if (index(',' // folders // ',', ',' // f%folder // ',') == 0) then
                    if (len(folders) > 0) folders = folders // ','
                    folders = folders // f%folder
                end if
            end associate
        end do
        text = '[Icon Theme]' // achar(10) // 'Name=' // set%theme // achar(10) // &
            'Comment=' // set%repo // ' at ' // set%commit // ' (' // set%licence // &
            '), installed by fortui icons fetch' // achar(10) // 'Directories=' // folders // achar(10)
        do k = 1, n
            if (index(text, '[' // set%files(k)%folder // ']') > 0) cycle
            text = text // achar(10) // '[' // set%files(k)%folder // ']' // achar(10) // &
                'Size=' // num(set%files(k)%size) // achar(10)
            if (set%scalable) then
                text = text // 'Type=Scalable' // achar(10) // 'MinSize=8' // achar(10) // 'MaxSize=512' // achar(10)
            else
                text = text // 'Type=Fixed' // achar(10)
            end if
        end do
        call file_write(file_join(root, 'index.theme'), transfer(text, [0_int8], len(text)), message)
        if (len(message) > 0) return
        ! the licence as upstream states it, with where the files came from
        call file_read(file_join(from, num(n + 1)), bytes, message)
        if (len(message) > 0) return
        text = set%theme // ': ' // set%licence // ', from https://github.com/' // set%repo // ' at ' // &
            set%commit // '. Upstream ' // set%licence_path // ':' // achar(10) // achar(10)
        call file_write(file_join(root, 'LICENSE'), [transfer(text, [0_int8], len(text)), bytes], message)
    end subroutine icon_set_install

    function url(set, path) result(u)
        type(icon_set_t), intent(in) :: set
        character(*), intent(in) :: path
        character(len=:), allocatable :: u
        integer :: k
        u = 'https://raw.githubusercontent.com/' // set%repo // '/' // set%commit // '/'
        do k = 1, len(path)
            if (path(k:k) == ' ') then
                u = u // '%20'
            else
                u = u // path(k:k)
            end if
        end do
    end function url

    function num(n) result(s)
        integer, intent(in) :: n
        character(len=:), allocatable :: s
        character(len=12) :: b
        write (b, '(i0)') n
        s = trim(b)
    end function num

end module fortui_icon_fetch
