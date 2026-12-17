module fortui_shell
    !! What makes a desktop application one program on the desktop: a single
    !! running instance that takes the files of later starts, and its entry
    !! in the desktop's lists of applications, so that the file manager and
    !! Finder offer it under Open With.
    !!
    !!     if (.not. ui_instance_claim("fortoffice", files)) stop   ! handed over
    !!     ...
    !!     path = ui_pop_open_file()   ! files of later starts, Finder, Dock
    !!
    !! A start without files opens its own window and leaves the running
    !! instance alone.
    use iso_c_binding, only: c_char, c_int, c_null_char, c_funptr
    use fortui_files, only: file_make_dirs
    implicit none
    private

    public :: ui_instance_claim, ui_instance_pop, ui_instance_waker, ui_install_desktop_entry, &
        ui_executable_path

    interface
        integer(c_int) function fui_instance_send(path, message) bind(C)
            import :: c_char, c_int
            character(kind=c_char), intent(in) :: path(*), message(*)
        end function fui_instance_send
        integer(c_int) function fui_instance_listen(path) bind(C)
            import :: c_char, c_int
            character(kind=c_char), intent(in) :: path(*)
        end function fui_instance_listen
        subroutine fui_instance_set_waker(fn) bind(C)
            import :: c_funptr
            type(c_funptr), value :: fn
        end subroutine fui_instance_set_waker
        integer(c_int) function fui_instance_pop(out, capacity) bind(C)
            import :: c_char, c_int
            character(kind=c_char), intent(out) :: out(*)
            integer(c_int), value :: capacity
        end function fui_instance_pop
        integer(c_int) function fui_absolute_path(path, out, capacity) bind(C)
            import :: c_char, c_int
            character(kind=c_char), intent(in) :: path(*)
            character(kind=c_char), intent(out) :: out(*)
            integer(c_int), value :: capacity
        end function fui_absolute_path
        integer(c_int) function fui_executable_path(out, capacity) bind(C)
            import :: c_char, c_int
            character(kind=c_char), intent(out) :: out(*)
            integer(c_int), value :: capacity
        end function fui_executable_path
    end interface

    integer, parameter :: CAP = 4096

contains

    logical function ui_instance_claim(app_id, files, socket) result(primary)
        !! False when an instance of `app_id` already runs on this display and
        !! took `files` (the caller ends); true when this start goes on, as the
        !! instance later starts hand their files to. `socket` names the
        !! meeting point in place of the one of the user and display (tests).
        character(*), intent(in) :: app_id, files(:)
        character(*), intent(in), optional :: socket
        character(len=:), allocatable :: where, message
        character(kind=c_char) :: buf(CAP)
        integer :: k, n
        primary = .true.
        if (present(socket)) then
            where = socket
        else
            where = socket_path(app_id)
        end if
        message = ""
        do k = 1, size(files)
            if (len_trim(files(k)) == 0) cycle
            n = fui_absolute_path(trim(files(k)) // c_null_char, buf, int(CAP, c_int))
            if (n > 0 .and. n < CAP) then
                message = message // from_c(buf, n) // achar(10)
            else
                message = message // trim(files(k)) // achar(10)
            end if
        end do
        if (len(message) > 0) then
            if (fui_instance_send(where // c_null_char, message // c_null_char) == 0) then
                primary = .false.
                return
            end if
        end if
        ! the first start, or one beside a running instance without files
        if (len(message) > 0 .or. fui_instance_send(where // c_null_char, c_null_char) == 1) &
            k = fui_instance_listen(where // c_null_char)
    end function ui_instance_claim

    function ui_instance_pop() result(path)
        !! The next file a later start handed over, else "".
        character(len=:), allocatable :: path
        character(kind=c_char) :: buf(CAP)
        integer :: n
        n = fui_instance_pop(buf, int(CAP, c_int))
        path = ""
        if (n > 0) path = from_c(buf, min(n, CAP - 1))
    end function ui_instance_pop

    subroutine ui_instance_waker(fn)
        !! The function that wakes the event loop when files arrive (ui_waker).
        type(c_funptr), intent(in) :: fn
        call fui_instance_set_waker(fn)
    end subroutine ui_instance_waker

    function ui_executable_path() result(path)
        !! The running program's file, "" where it cannot be found.
        character(len=:), allocatable :: path
        character(kind=c_char) :: buf(CAP)
        integer :: n
        n = fui_executable_path(buf, int(CAP, c_int))
        path = ""
        if (n > 0 .and. n < CAP) path = from_c(buf, n)
    end function ui_executable_path

    logical function ui_install_desktop_entry(app_id, name, comment, mime_types, extensions, &
            categories, dir) result(ok)
        !! Lists the running program among the desktop's applications for the
        !! documents of `mime_types` (separated by ";") so that the file
        !! manager offers it under Open With: a desktop entry in
        !! ~/.local/share/applications on Linux, on macOS an application in
        !! ~/Applications that declares the document `extensions` (separated
        !! by ";"). `dir` places it elsewhere (tests). Nothing is made the
        !! default for those documents.
        character(*), intent(in) :: app_id, name, comment, mime_types, extensions, categories
        character(*), intent(in), optional :: dir
        character(len=:), allocatable :: exe, home, target
        exe = ui_executable_path()
        ok = .false.
        if (len(exe) == 0) return
        home = env("HOME")
#ifdef __APPLE__
        target = home // "/Applications"
        if (present(dir)) target = dir
        ok = app_bundle(target // "/" // name // ".app", app_id, name, exe, extensions)
        if (len(mime_types) + len(comment) + len(categories) < 0) ok = .false.
#else
        target = env("XDG_DATA_HOME")
        if (len(target) == 0) target = home // "/.local/share"
        target = target // "/applications"
        if (present(dir)) target = dir
        if (.not. file_make_dirs(target)) return
        ok = write_text(target // "/" // app_id // ".desktop", &
            "[Desktop Entry]" // achar(10) // &
            "Type=Application" // achar(10) // &
            "Name=" // name // achar(10) // &
            "Comment=" // comment // achar(10) // &
            "Exec=" // quoted(exe) // " %F" // achar(10) // &
            "Icon=" // app_id // achar(10) // &
            "Terminal=false" // achar(10) // &
            "MimeType=" // mime_types // ";" // achar(10) // &
            "Categories=" // categories // ";" // achar(10) // &
            "StartupWMClass=" // app_id // achar(10))
        if (len(extensions) < 0) ok = .false.
#endif
    end function ui_install_desktop_entry

    logical function app_bundle(bundle, app_id, name, exe, extensions) result(ok)
        !! A macOS application whose program is a link to `exe`, registered
        !! with Launch Services, which then sends it the files opened in Finder.
        character(*), intent(in) :: bundle, app_id, name, exe, extensions
        character(len=:), allocatable :: plist, types, ext
        integer :: a, b, link_stat
        ok = .false.
        if (.not. file_make_dirs(bundle // "/Contents/MacOS")) return
        types = ""
        a = 1
        do while (a <= len(extensions))
            b = index(extensions(a:), ";")
            if (b == 0) then
                ext = extensions(a:)
                a = len(extensions) + 1
            else
                ext = extensions(a:a + b - 2)
                a = a + b
            end if
            if (len(ext) > 0) types = types // "<string>" // ext // "</string>"
        end do
        plist = '<?xml version="1.0" encoding="UTF-8"?>' // achar(10) // &
            '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" ' // &
            '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">' // achar(10) // &
            '<plist version="1.0"><dict>' // &
            '<key>CFBundleName</key><string>' // name // '</string>' // &
            '<key>CFBundleIdentifier</key><string>org.lazy-fortran.' // app_id // '</string>' // &
            '<key>CFBundleExecutable</key><string>' // app_id // '</string>' // &
            '<key>CFBundlePackageType</key><string>APPL</string>' // &
            '<key>CFBundleShortVersionString</key><string>1.0</string>' // &
            '<key>NSHighResolutionCapable</key><true/>' // &
            '<key>CFBundleDocumentTypes</key><array><dict>' // &
            '<key>CFBundleTypeRole</key><string>Editor</string>' // &
            '<key>LSHandlerRank</key><string>Alternate</string>' // &
            '<key>CFBundleTypeExtensions</key><array>' // types // '</array>' // &
            '</dict></array></dict></plist>' // achar(10)
        if (.not. write_text(bundle // "/Contents/Info.plist", plist)) return
        call execute_command_line("rm -f " // quoted(bundle // "/Contents/MacOS/" // app_id) // &
            " && ln -s " // quoted(exe) // " " // quoted(bundle // "/Contents/MacOS/" // app_id), &
            exitstat=link_stat)
        if (link_stat /= 0) return
        call execute_command_line("/System/Library/Frameworks/CoreServices.framework/Frameworks/" // &
            "LaunchServices.framework/Support/lsregister -f " // quoted(bundle), exitstat=link_stat)
        ok = .true.
    end function app_bundle

    function socket_path(app_id) result(path)
        !! One meeting point per user and display.
        character(*), intent(in) :: app_id
        character(len=:), allocatable :: path, dir, display
        integer :: k
        dir = env("XDG_RUNTIME_DIR")
        if (len(dir) == 0) dir = env("TMPDIR")
        if (len(dir) == 0) dir = "/tmp"
        if (dir(len(dir):len(dir)) == "/") dir = dir(1:len(dir) - 1)
        display = env("WAYLAND_DISPLAY")
        if (len(display) == 0) display = env("DISPLAY")
        if (len(display) == 0) display = "local"
        do k = 1, len(display)
            if (display(k:k) == "/" .or. display(k:k) == ":") display(k:k) = "_"
        end do
        path = dir // "/" // app_id // "-" // env("USER") // "-" // display // ".sock"
        ! a Unix socket's path holds at most 107 bytes
        if (len(path) > 100) path = "/tmp/" // app_id // "-" // env("USER") // "-" // display // ".sock"
    end function socket_path

    function env(name) result(v)
        character(*), intent(in) :: name
        character(len=:), allocatable :: v
        character(len=1024) :: buf
        integer :: n, st
        call get_environment_variable(name, buf, n, st)
        v = ""
        if (st == 0 .and. n > 0) v = buf(1:n)
    end function env

    function quoted(s) result(q)
        !! `s` for a shell and for a desktop entry's Exec line.
        character(*), intent(in) :: s
        character(len=:), allocatable :: q
        integer :: k
        q = '"'
        do k = 1, len(s)
            if (s(k:k) == '"' .or. s(k:k) == '\' .or. s(k:k) == '$' .or. s(k:k) == '`') q = q // '\'
            q = q // s(k:k)
        end do
        q = q // '"'
    end function quoted

    logical function write_text(path, text) result(ok)
        character(*), intent(in) :: path, text
        integer :: u, ios
        open (newunit=u, file=path, access="stream", form="unformatted", status="replace", iostat=ios)
        ok = ios == 0
        if (.not. ok) return
        write (u, iostat=ios) text
        ok = ios == 0
        close (u)
    end function write_text

    function from_c(buf, n) result(s)
        character(kind=c_char), intent(in) :: buf(*)
        integer, intent(in) :: n
        character(len=:), allocatable :: s
        integer :: k
        allocate (character(len=n) :: s)
        do k = 1, n
            s(k:k) = buf(k)
        end do
    end function from_c

end module fortui_shell
