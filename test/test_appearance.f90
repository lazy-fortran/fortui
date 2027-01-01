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
#if !defined(_WIN32) && !defined(__APPLE__)
    use iso_c_binding, only: c_int, c_char, c_null_char, c_funloc
    use appearance_calls, only: calls, called
    use fortui_system, only: system_appearance, appearance_watch
    implicit none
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
        integer(c_int) function usleep(us) bind(C)
            import :: c_int
            integer(c_int), value :: us
        end function usleep
    end interface
    character(len=*), parameter :: FOLDER = "build/test-appearance"
    integer :: k

    call execute_command_line("mkdir -p " // FOLDER // "/gtk-3.0", exitstat=k)
    call check(k == 0, "a folder for the settings")
    ! No bus, so the settings file is all there is.
    if (setenv("XDG_CONFIG_HOME" // c_null_char, FOLDER // c_null_char, 1_c_int) /= 0) error stop
    if (setenv("DBUS_SESSION_BUS_ADDRESS" // c_null_char, "unix:path=/nowhere" // c_null_char, 1_c_int) /= 0) error stop
    if (unsetenv("GTK_THEME" // c_null_char) /= 0) error stop
    call choose("Adwaita")
    call check(system_appearance() == 2, "light at first")
    call check(appearance_watch(c_funloc(called)) == 1, "changes are told")
    if (usleep(200000_c_int) /= 0) continue
    call check(calls == 0, "nothing changed, nobody is called")
    call choose("Adwaita-dark")
    do k = 1, 200
        if (calls > 0) exit
        if (usleep(10000_c_int) /= 0) continue
    end do
    call check(calls == 1, "the change calls the waker once")
    call check(system_appearance() == 1, "dark after the change")
    print '(a)', "fortui appearance tests passed"

contains

    subroutine choose(name)
        character(*), intent(in) :: name
        integer :: u
        ! Written beside it and moved, as the desktops do: no half file is ever read.
        open (newunit=u, file=FOLDER // "/new", status="replace")
        write (u, '(a)') "[Settings]", "gtk-theme-name=" // name
        close (u)
        call rename(FOLDER // "/new", FOLDER // "/gtk-3.0/settings.ini")
    end subroutine choose

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        print '(a)', "FAIL: " // what
        error stop 1
    end subroutine check
#endif
end program test_appearance
