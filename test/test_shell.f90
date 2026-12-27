program test_shell
    !! One running instance: the first start listens, a later start with files
    !! hands them over (made absolute) and is told to end, a start without
    !! files goes on beside it. The desktop entry lists the program for its
    !! documents.
    use fortui_shell, only: ui_instance_claim, ui_instance_listen, ui_instance_send, &
        ui_instance_pop, ui_install_desktop_entry, ui_executable_path
    use fortstd_status, only: status_t
    use fortstd_system, only: file_remove, folder_create_temporary, folder_remove_tree, name_resolve
    implicit none
    integer :: fails = 0, k, u
    character(len=:), allocatable :: dir, sock, got, text, exe, whole
    type(status_t) :: status
    character(len=0) :: none(0)
    character(len=256) :: line
    character(len=1024) :: files(2)
    logical :: there, primary

    call folder_create_temporary("fortui-shell-", dir, status)
    call check(status%ok(), "a temporary folder")
    sock = dir // "/sock"
    ! a listener's name has at most 103 bytes, less than some $TMPDIR
    if (len(sock) > 103) sock = "/tmp/" // dir(index(dir, "/", back=.true.) + 1:) // ".sock"
    call check(ui_instance_claim("app", none, socket=sock), 'the first start goes on')
    inquire (file=sock, exist=there)
    call check(there, 'and listens')

    open (newunit=u, file=dir // "/doc.docx", status="replace")
    close (u)
    call name_resolve(dir // "/doc.docx", whole, status)
    ! a named array: gfortran 16 sizes [character(len=N) :: dir // ...] by dir
    files(1) = dir // "/./doc.docx"
    files(2) = dir // "/gone.docx"
    primary = ui_instance_claim("app", files, socket=sock)
    call check(.not. primary, 'a later start with files hands them over')
    got = wait_pop()
    call check(got == whole, 'the running instance gets the file made absolute: ' // got)
    got = wait_pop()
    call check(got == dir // "/gone.docx", 'a missing file is handed over as given')
    call check(ui_instance_claim("app", none, socket=sock), 'a start without files goes on beside it')

    call check(.not. ui_instance_listen(sock), 'nobody else can listen there')
    call check(ui_instance_send(sock, "new" // achar(10)), 'any line can be sent')
    got = wait_pop()
    call check(got == "new", 'and arrives: ' // got)
    call check(.not. ui_instance_send(sock // "2", "new" // achar(10)), 'nobody listens elsewhere')

    exe = ui_executable_path()
    call check(len(exe) > 0 .and. index(exe, "test_shell") > 0, 'the program knows its file')
#if !defined(__APPLE__) && !defined(_WIN32)
    call check(ui_install_desktop_entry("fortui-test", "FortUI test", "A test", &
        "application/x-test", "tst", "Utility", dir=dir), 'the desktop entry is written')
    text = ""
    open (newunit=u, file=dir // "/fortui-test.desktop", status="old", action="read")
    do
        read (u, '(a)', iostat=k) line
        if (k /= 0) exit
        text = text // trim(line) // achar(10)
    end do
    close (u)
    call check(index(text, 'MimeType=application/x-test;') > 0, 'it lists the documents')
    call check(index(text, 'Exec="' // exe // '" %F') > 0, 'and starts this program with the files')
#endif

    call folder_remove_tree(dir, status)
    call file_remove(sock, status)
    call file_remove(sock // ".lock", status)
    if (fails > 0) then
        print '(i0,a)', fails, ' shell checks failed'
        error stop 1
    end if
    print '(a)', 'shell: all checks passed'

contains

    function wait_pop() result(p)
        character(len=:), allocatable :: p
        integer :: tries
        integer(8) :: t0, t1, rate
        p = ""
        do tries = 1, 400
            p = ui_instance_pop()
            if (len(p) > 0) return
            call system_clock(t0, rate)
            do
                call system_clock(t1)
                if (real(t1 - t0) / real(rate) > 0.005) exit
            end do
        end do
    end function wait_pop

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', 'FAIL: ' // what
        end if
    end subroutine check

end program test_shell
