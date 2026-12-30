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
    use, intrinsic :: iso_c_binding, only: c_ptr, c_null_ptr, c_funptr, c_associated, &
        c_f_procpointer
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_network, only: connection_t, listener_t, network_accept, network_close, &
        network_connect_local, network_listen_local, network_receive, network_send
    use fortstd_parallel, only: background_t, background_start, lock_t, lock_take, lock_give
    use fortstd_status, only: status_t
    use fortstd_system, only: folder_temporary, name_resolve, program_own
    use fortui_files, only: file_make_dirs
    implicit none
    private

    public :: ui_instance_claim, ui_instance_send, ui_instance_listen, ui_instance_pop, &
        ui_instance_waker, ui_install_desktop_entry, &
        ui_executable_path

    abstract interface
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    ! gfortran gives a procedure pointer of a module its bare name for the
    ! linker, a component has none.
    type :: waker_t
        procedure(wake_t), pointer, nopass :: wake => null()
    end type waker_t

    !! The thread `attend` alone uses the listener. What stands below the lock
    !! it shares with the event loop.
    type(background_t), save :: background
    type(listener_t), save :: listener
    type(lock_t), save, target :: lock
    character(len=:), allocatable, save :: arrived      ! one name in each line
    type(waker_t), save :: waker

    integer(int64), parameter :: PATIENCE = 5000000000_int64
    integer, parameter :: LONGEST_LIST = 1048576

contains

    logical function ui_instance_claim(app_id, files, socket) result(primary)
        !! False when an instance of `app_id` already runs on this display and
        !! took `files` (the caller ends); true when this start goes on, as the
        !! instance later starts hand their files to. `socket` names the
        !! meeting point in place of the one of the user and display (tests).
        character(*), intent(in) :: app_id, files(:)
        character(*), intent(in), optional :: socket
        character(len=:), allocatable :: where, message, whole
        type(status_t) :: status
        integer :: k
        primary = .true.
        if (present(socket)) then
            where = socket
        else
            where = socket_path(app_id)
        end if
        message = ""
        do k = 1, size(files)
            if (len_trim(files(k)) == 0) cycle
            call name_resolve(trim(files(k)), whole, status)
            if (.not. status%ok()) whole = trim(files(k))
            message = message // whole // achar(10)
        end do
        if (len(message) > 0) then
            primary = .not. ui_instance_send(where, message)
            if (.not. primary) return
        end if
        if (ui_instance_listen(where) .or. len(message) == 0) return
        ! another start may have been faster
        primary = .not. ui_instance_send(where, message)
    end function ui_instance_claim

    logical function ui_instance_send(socket, lines)
        !! Hands `lines`, each ended by a line feed, to the instance that
        !! listens at `socket`. False when none does.
        character(*), intent(in) :: socket, lines
        type(connection_t) :: connection
        type(status_t) :: status, ignored
        call network_connect_local(connection, socket, status, PATIENCE)
        if (status%ok()) call network_send(connection, lines, status, PATIENCE)
        ui_instance_send = status%ok()
        call network_close(connection, ignored)
    end function ui_instance_send

    logical function ui_instance_listen(socket)
        !! From now on `ui_instance_pop` gives the lines sent to `socket`, a
        !! file name of at most 103 bytes. False when another instance listens
        !! there or this one already does somewhere.
        character(*), intent(in) :: socket
        type(status_t) :: status
        ui_instance_listen = .false.
        if (allocated(arrived)) return
#ifdef FORTUI_FORTOS
        return ! nothing takes the lists beside the program, as there are no threads
#endif
        call network_listen_local(listener, socket, status)
        if (.not. status%ok()) return
        arrived = ""
        call background_start(background, attend, c_null_ptr)
        ui_instance_listen = .true.
    end function ui_instance_listen

    recursive subroutine attend(context)
        !! Takes the lists of later starts for as long as the program runs.
        type(c_ptr), intent(in) :: context
        type(connection_t) :: connection
        type(status_t) :: status
        character(len=:), allocatable :: list, part
        type(waker_t) :: now
        if (c_associated(context)) return
        do
            call network_accept(connection, listener, status)
            if (.not. status%ok()) return
            list = ""
            do while (len(list) < LONGEST_LIST)
                call network_receive(connection, part, status, PATIENCE)
                if (.not. status%ok() .or. len(part) == 0) exit
                list = list // part
            end do
            call network_close(connection, status)
            ! what a program that ended in between has sent is not complete
            list = list(:index(list, achar(10), back=.true.))
            if (len(list) == 0) cycle
            call lock_take(lock)
            arrived = arrived // list
            now = waker
            call lock_give(lock)
            if (associated(now%wake)) call now%wake()
        end do
    end subroutine attend

    function ui_instance_pop() result(path)
        !! The next file or line a later start handed over, else "".
        character(len=:), allocatable :: path
        integer :: n
        path = ""
        if (.not. allocated(arrived)) return
        call lock_take(lock)
        n = index(arrived, achar(10))
        if (n > 0) then
            path = arrived(:n - 1)
            arrived = arrived(n + 1:)
        end if
        call lock_give(lock)
    end function ui_instance_pop

    subroutine ui_instance_waker(fn)
        !! The function that wakes the event loop when files arrive (ui_waker).
        type(c_funptr), intent(in) :: fn
        call lock_take(lock)
        waker%wake => null()
        if (c_associated(fn)) call c_f_procpointer(fn, waker%wake)
        call lock_give(lock)
    end subroutine ui_instance_waker

    function ui_executable_path() result(path)
        !! The running program's file, "" where it cannot be found.
        character(len=:), allocatable :: path
        type(status_t) :: status
        call program_own(path, status)
        if (.not. status%ok()) path = ""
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
        character(len=:), allocatable :: path, dir, display, user
        integer :: k
        dir = env("XDG_RUNTIME_DIR")
        if (len(dir) == 0) call folder_temporary(dir)
        user = env("USER")
        if (len(user) == 0) user = env("USERNAME")
        if (dir(len(dir):len(dir)) == "/") dir = dir(1:len(dir) - 1)
        display = env("WAYLAND_DISPLAY")
        if (len(display) == 0) display = env("DISPLAY")
        if (len(display) == 0) display = "local"
        do k = 1, len(display)
            if (display(k:k) == "/" .or. display(k:k) == ":") display(k:k) = "_"
        end do
        path = dir // "/" // app_id // "-" // user // "-" // display // ".sock"
        ! the longest name of a listener is 103 bytes
        if (len(path) > 100) path = "/tmp/" // app_id // "-" // user // "-" // display // ".sock"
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

end module fortui_shell
