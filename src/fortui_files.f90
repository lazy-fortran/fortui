module fortui_files
    !! Owned file content and UTF-8 paths. Browser selections carry bytes and a
    !! display name, never a path into the user's filesystem.
    use iso_fortran_env, only: int8, int64
    use fortstd_status, only: status_t
    use fortstd_string, only: string_list_t
    use fortstd_system, only: file_t, file_info_t, file_close, file_info, file_open, &
        file_read_all, folder_t, folder_close, folder_create, folder_exists, folder_list, &
        folder_open, name_resolve, KIND_FOLDER, OPEN_READ
    implicit none
    private
    integer, parameter, public :: FILE_IDLE = 0, FILE_PENDING = 1, FILE_ACCEPTED = 2, &
        FILE_CANCELLED = 3, FILE_FAILED = 4, FILE_UNSUPPORTED = 5
    type, public :: file_entry_t
        character(len=:), allocatable :: name
        logical :: directory = .false.
    end type
    public :: file_list, file_read, file_write, file_join, file_parent, file_name, file_home
    public :: file_is_directory, file_matches, file_lower, file_is_readable, file_absolute
    public :: file_make_dirs
contains
    subroutine file_list(path, entries, message, extensions, hidden)
        character(*), intent(in) :: path
        type(file_entry_t), allocatable, intent(out) :: entries(:)
        character(:), allocatable, intent(out) :: message
        character(*), intent(in), optional :: extensions
        logical, intent(in), optional :: hidden
        type(file_entry_t) :: item
        type(string_list_t) :: names
        type(file_info_t) :: info
        type(folder_t) :: folder
        type(status_t) :: status, closing
        integer, allocatable :: kinds(:)
        integer :: n, i, j
        logical :: show_hidden, directory
        show_hidden = .false.
        if (present(hidden)) show_hidden = hidden
        message = ""
        call folder_open(folder, trim(path), status)
        if (.not. status%ok()) then
            message = "Cannot read this folder. Check its location and permissions."
            allocate(entries(0))
            return
        end if
        call folder_list(".", names, kinds, status, folder)
        if (.not. status%ok()) message = "The folder changed or could not be read completely."
        allocate(entries(names%n))
        n = 0
        do i = 1, names%n
            associate (name => names%items(i)%s)
                ! A link counts as what it leads to.
                call file_info(name, info, status, folder)
                directory = status%ok() .and. info%kind == KIND_FOLDER
                if (.not. show_hidden) then
                    if (name(1:1) == "." .or. info%hidden) cycle
                end if
                if (.not. directory .and. present(extensions)) then
                    if (.not. file_matches(name, extensions)) cycle
                end if
                n = n + 1
                entries(n) = file_entry_t(name, directory)
            end associate
        end do
        call folder_close(folder, closing)
        entries = entries(1:n)
        ! Folders first, with stable case-insensitive name ordering.
        do i = 2, n
            item = entries(i)
            j = i - 1
            do while (j >= 1)
                if (.not. after(entries(j), item)) exit
                entries(j + 1) = entries(j)
                j = j - 1
            end do
            entries(j + 1) = item
        end do
    end subroutine
    logical function after(a, b)
        type(file_entry_t), intent(in) :: a, b
        if (a%directory .neqv. b%directory) then
            after = b%directory
        else
            after = file_lower(a%name) > file_lower(b%name)
        end if
    end function
    subroutine file_read(path, bytes, message)
        character(*), intent(in) :: path
        integer(int8), allocatable, intent(out) :: bytes(:)
        character(:), allocatable, intent(out) :: message
        character(:), allocatable :: text
        type(status_t) :: status
        message = ""
        allocate(bytes(0))
        call file_read_all(path, text, status)
        if (.not. status%ok()) then
            message = "Cannot open this file. Check its location and permissions."
        else if (len(text, int64) > huge(0)) then
            message = "This file is too large to open."
        else
            bytes = transfer(text, bytes)
        end if
    end subroutine
    subroutine file_write(path, bytes, message)
        !! Writes `bytes` to `path`, replacing the file; `message` is empty on
        !! success. In the browser the file lands in memory: ui_offer_file
        !! hands it to the visitor.
        character(*), intent(in) :: path
        integer(int8), intent(in) :: bytes(:)
        character(:), allocatable, intent(out) :: message
        integer :: unit, ios
        message = ""
        open(newunit=unit, file=path, access="stream", form="unformatted", &
            status="replace", action="write", iostat=ios)
        if (ios /= 0) then
            message = "Cannot write this file. Check its location and permissions."
            return
        end if
        write(unit, iostat=ios) bytes
        if (ios /= 0) message = "Cannot write this file."
        close(unit)
    end subroutine file_write
    logical function file_make_dirs(path)
        !! Create directory `path` with its missing parents; whether it exists.
        character(*), intent(in) :: path
        type(status_t) :: status
        call folder_create(path, status, permissions=int(o'700'), parents=.true.)
        file_make_dirs = status%ok()
    end function file_make_dirs

    logical function file_is_readable(path)
        character(*), intent(in) :: path
        type(file_t) :: file
        type(status_t) :: status
        file_is_readable = .false.
        if (folder_exists(path)) return
        call file_open(file, path, OPEN_READ, status)
        file_is_readable = status%ok()
        if (file_is_readable) call file_close(file, status)
    end function
    logical function file_is_directory(path)
        character(*), intent(in) :: path
        file_is_directory = folder_exists(path)
    end function
    function file_absolute(path) result(s)
        character(*), intent(in) :: path
        character(:), allocatable :: s
        type(status_t) :: status
        call name_resolve(path, s, status)
        if (.not. status%ok()) s = path
        s = file_slashes(s)
    end function
    function file_home() result(s)
        character(:), allocatable :: s
        character(4096) :: v
        integer :: st
        call get_environment_variable("HOME", v, status=st)
        if (st /= 0 .or. len_trim(v) == 0) &
            call get_environment_variable("USERPROFILE", v, status=st)
        s = "."
        if (st == 0 .and. len_trim(v) > 0) s = file_slashes(trim(v))
    end function
    pure function file_slashes(s) result(t)
        character(*), intent(in) :: s
        character(len(s)) :: t
        integer :: i
        t = s
        do i = 1, len(t)
            if (iachar(t(i:i)) == 92) t(i:i) = "/"
        end do
    end function
    function file_join(dir, name) result(s)
        character(*), intent(in) :: dir, name
        character(:), allocatable :: s, p
        p = file_slashes(trim(name))
        s = p
        if (len(p) == 0) then
            s = dir
            return
        end if
        if (p(1:1) == "/") return
        if (len(p) > 1) then
            if (p(2:2) == ":") return
        end if
        s = file_slashes(trim(dir))
        if (len(s) > 0) then
            if (s(len(s):) /= "/") s = s // "/"
        end if
        s = s // p
    end function
    function file_parent(path) result(s)
        character(*), intent(in) :: path
        character(:), allocatable :: s
        integer :: k, root
        s = file_slashes(trim(path))
        root = 1
        if (len(s) >= 3) then
            if (s(2:3) == ":/") root = 3
        end if
        do while (len(s) > root)
            if (s(len(s):) /= "/") exit
            s = s(:len(s) - 1)
        end do
        k = index(s, "/", back=.true.)
        if (k == 0) then
            s = "."
        else
            s = s(:max(k - 1, root))
        end if
    end function
    function file_name(path) result(s)
        character(*), intent(in) :: path
        character(:), allocatable :: s
        integer :: k
        s = file_slashes(trim(path))
        k = index(s, "/", back=.true.)
        s = s(k + 1:)
    end function
    pure logical function file_matches(name, extensions) result(ok)
        character(*), intent(in) :: name, extensions
        character(:), allocatable :: ext, choices
        integer :: k
        ok = len_trim(extensions) == 0 .or. trim(extensions) == "*"
        if (ok) return
        k = index(name, ".", back=.true.)
        if (k == 0) return
        ext = file_lower(name(k:))
        choices = "," // file_lower(trim(extensions)) // ","
        ok = index(choices, "," // ext // ",") > 0
    end function
    pure function file_lower(s) result(t)
        character(*), intent(in) :: s
        character(len(s)) :: t
        integer :: k, c
        t = s
        do k = 1, len(s)
            c = iachar(s(k:k))
            if (c >= 65 .and. c <= 90) t(k:k) = achar(c + 32)
        end do
    end function
end module fortui_files
