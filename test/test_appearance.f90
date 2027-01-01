module appearance_calls
    use iso_c_binding, only: c_int
    implicit none
    integer, volatile :: calls = 0
contains
    subroutine called() bind(C)
        calls = calls + 1
    end subroutine called
end module appearance_calls

program test_appearance
    !! A change of the desktop from light to dark is told: the watcher calls the
    !! waker and the new answer is there without asking the desktop again.
    use iso_c_binding, only: c_int, c_char, c_null_char, c_funloc
    use appearance_calls, only: calls, called
    use fortui_system, only: system_appearance, appearance_watch
    implicit none
    interface
        subroutine test_rest(ms) bind(C)
            import :: c_int
            integer(c_int), value :: ms
        end subroutine test_rest
    end interface
#if defined(_WIN32)
    character(len=*), parameter :: PLACE = &
        "HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize /v AppsUseLightTheme"
#elif !defined(__APPLE__)
    interface
        integer(c_int) function setenv(name, value, over) bind(C)
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*), value(*)
            integer(c_int), value :: over
        end function setenv
        integer(c_int) function unsetenv(name) bind(C)
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*)
        end function unsetenv
    end interface
    character(len=*), parameter :: FOLDER = "build/test-appearance"
#endif
    integer :: before, k

#if defined(_WIN32)
    before = system_appearance() ! the user's own, set again at the end
#elif defined(__APPLE__)
    before = 0 ! nothing but this program's own settings is written
#else
    before = 0
    call execute_command_line("mkdir -p " // FOLDER // "/gtk-3.0", exitstat=k)
    call check(k == 0, "a folder for the settings")
    ! No bus, so the settings file is all there is.
    if (setenv("XDG_CONFIG_HOME" // c_null_char, FOLDER // c_null_char, 1_c_int) /= 0) error stop
    if (setenv("DBUS_SESSION_BUS_ADDRESS" // c_null_char, "unix:path=/nowhere" // c_null_char, 1_c_int) /= 0) error stop
    if (unsetenv("GTK_THEME" // c_null_char) /= 0) error stop
#endif
    call choose(2)
    call check(system_appearance() == 2, "light at first")
    call check(appearance_watch(c_funloc(called)) == 1, "changes are told")
    call test_rest(200_c_int)
    call check(calls == 0, "nothing changed, nobody is called")
    call choose(1)
    do k = 1, 200
        if (calls > 0) exit
        call test_rest(10_c_int)
    end do
    call check(calls == 1, "the change calls the waker once")
    call check(system_appearance() == 1, "dark after the change")
    call choose(before)
    print '(a)', "fortui appearance tests passed"

contains

    subroutine choose(look)
        !! The desktop becomes dark (1) or light (2), or what it was (0).
        integer, intent(in) :: look
#if defined(_WIN32)
        character(len=1) :: value
        write (value, '(i1)') merge(0, 1, look == 1)
        call execute_command_line("reg add " // PLACE // " /t REG_DWORD /d " // value // " /f >NUL", exitstat=k)
#elif defined(__APPLE__)
        character(len=*), parameter :: OWN = " test_appearance AppleInterfaceStyle"
        if (look == 0) call execute_command_line("defaults delete" // OWN, exitstat=k)
        if (look == 1) call execute_command_line("defaults write" // OWN // " Dark", exitstat=k)
        if (look == 2) call execute_command_line("defaults write" // OWN // " Light", exitstat=k)
#else
        integer :: u
        k = 0
        if (look == 0) return
        ! Written beside it and moved, as the desktops do: no half file is ever read.
        open (newunit=u, file=FOLDER // "/new", status="replace")
        write (u, '(a)') "[Settings]", "gtk-theme-name=" // trim(merge("Adwaita-dark", "Adwaita     ", look == 1))
        close (u)
        call rename(FOLDER // "/new", FOLDER // "/gtk-3.0/settings.ini")
#endif
        call check(k == 0, "the setting is written")
    end subroutine choose

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        print '(a)', "FAIL: " // what
        error stop 1
    end subroutine check
end program test_appearance
