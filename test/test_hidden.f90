#if !defined(_WIN32) && !defined(__APPLE__)
program test_hidden
    !! A window that the desktop puts away paints nothing. This program plays
    !! the desktop in a thread of its own.
    use iso_c_binding, only: c_ptr, c_null_ptr, c_int, c_char, c_null_char
    use fortstd_network
    use fortstd_parallel, only: background_t, background_start, background_wait
    use fortstd_status, only: status_t
    use fortstd_system, only: folder_create_temporary, folder_remove_tree, time_sleep
    use fortui
    use fortui_gui, only: gui_backend_t
    use fortwin_wire
    implicit none
    interface
        integer(c_int) function setenv(name, value, overwrite) bind(C, name="setenv")
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: name(*), value(*)
            integer(c_int), value :: overwrite
        end function
    end interface
    type(listener_t), save :: listener
    type(background_t) :: desktop
    type(status_t) :: status
    character(len=:), allocatable :: folder
    character(len=8) :: line
    integer, save, volatile :: before = 0, hidden = 0, after = 0   ! counted by the desktop
    logical :: is_leaving = .false.
    integer :: stat, j, k
    type(canvas_view_t) :: view
    real :: now, last = 0.0, passed = 0.0, seen_time = 0.0, hidden_time = 0.0

    call folder_create_temporary("fortui", folder, status)
    call network_listen_local(listener, folder // "/desk", status)
    if (.not. status%ok()) error stop "no desktop"
    if (setenv("FORTDESK" // c_null_char, folder // "/desk" // c_null_char, 1_c_int) /= 0) error stop
    call background_start(desktop, play_desktop, c_null_ptr)
    call ui_init(gui_backend_t(), 200, 100, "hidden", stat=stat)
    if (stat /= 0) error stop "no window"
    do k = 1, 1000
        call ui_request_frame()
        call ui_frame_begin()
        if (ui_should_close()) exit
        write (line, '(i0)') k
        call text(line)
        call canvas_begin("large", view, width=1500.0, height=1000.0, fill=k)
        do j = 1, 20
            call canvas_rect(0.0, 0.0, 1500.0, 1000.0, ior(ishft(64, 24), 1000 * j + k))
        end do
        call canvas_end(view)
        call ui_present()
        if (k == 5 .or. k == 30 .or. k == 35 .or. k == 60) then
            call cpu_time(now)
            passed = now - last
            last = now
            if (k == 60) hidden_time = passed
            if (k == 30) seen_time = passed
        end if
        if (k == 30) call ui_set_title("hide me")
        if (k == 60) call ui_set_title("show me")
        if (k <= 60) cycle
        call time_sleep(10000000_8)             ! until the desktop has shown the window again
        if (is_leaving .or. k < 90 .or. (after == 0 .and. k < 950)) cycle
        call ui_set_title("close me")
        is_leaving = .true.
    end do
    call ui_shutdown()
    call background_wait(desktop)
    call network_close(listener, status)
    call folder_remove_tree(folder, status)
    print '(a, 3(1x, i0))', "pictures before, while hidden and after:", before, hidden, after
    print '(a, 2(1x, f0.3))', "seconds for 25 pictures that are seen and that are not:", seen_time, hidden_time
    if (hidden_time > 0.2 * seen_time) error stop 1
    ! One may still have been on its way when the window was put away
    if (before < 2 .or. hidden > 1 .or. after < 1) error stop 1

contains

    subroutine play_desktop(context)
        type(c_ptr), intent(in) :: context
        type(connection_t) :: c
        type(status_t) :: s
        type(message_t) :: m
        character(len=:), allocatable :: buffer, part
        logical :: got, broken
        integer :: phase
        associate (unused => context); end associate
        buffer = ""
        phase = 1
        call network_accept(c, listener, s, limit=5000000000_8)
        do while (s%ok())
            call wire_take(buffer, m, got, broken)
            if (.not. got) then
                call network_receive(c, part, s, limit=5000000000_8)
                if (len(part) == 0) exit
                buffer = buffer // part
                cycle
            end if
            if (m%verb == "open") call network_send(c, wire_message("welcome", [1, 100, 2]) // &
                wire_message("state", [1, 1500, 1000, 100, STATE_IS_SEEN]), s)
            if (m%verb == "frame") then
                if (phase == 1) before = before + 1
                if (phase == 2) hidden = hidden + 1
                if (phase == 3) after = after + 1
                call network_send(c, wire_message("taken", [m%n(1)]), s)
            end if
            if (m%verb /= "title") cycle
            select case (m%text)
            case ("hide me")
                phase = 2
                call network_send(c, wire_message("state", [2, 1500, 1000, 100, 0]), s)
            case ("show me")
                phase = 3
                call network_send(c, wire_message("state", [3, 1500, 1000, 100, STATE_IS_SEEN]), s)
            case ("close me")
                call network_send(c, wire_message("close"), s)
            end select
        end do
        call network_close(c, s)
    end subroutine play_desktop
end program test_hidden
#else
program test_hidden
end program test_hidden
#endif
