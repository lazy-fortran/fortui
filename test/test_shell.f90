program test_shell
    !! One running instance: the first start listens, a later start with files
    !! hands them over (made absolute) and is told to end, a start without
    !! files goes on beside it. The desktop entry lists the program for its
    !! documents.
    use fortui_shell, only: ui_instance_claim, ui_instance_pop, ui_install_desktop_entry, &
        ui_executable_path
    implicit none
    integer :: fails = 0, k, u
    character(len=:), allocatable :: dir, sock, got, text, exe
    character(len=0) :: none(0)
    character(len=256) :: line
    character(len=1024) :: files(2)
    logical :: there, primary

    dir = tmpdir()
    ! in /tmp: a Unix socket's path holds at most 107 bytes, less than some $TMPDIR
    write (line, '(a,i0,a)') "/tmp/fortui-shell-", getpid(), ".sock"
    sock = trim(line)
    call check(ui_instance_claim("app", none, socket=sock), 'the first start goes on')
    inquire (file=sock, exist=there)
    call check(there, 'and listens')

    open (newunit=u, file=dir // "/doc.docx", status="replace")
    close (u)
    ! a named array: gfortran 16 sizes [character(len=N) :: dir // ...] by dir
    files(1) = dir // "/./doc.docx"
    files(2) = dir // "/gone.docx"
    primary = ui_instance_claim("app", files, socket=sock)
    call check(.not. primary, 'a later start with files hands them over')
    got = wait_pop()
    call check(got == real_dir(dir) // "/doc.docx", 'the running instance gets the file made absolute: ' // got)
    got = wait_pop()
    call check(got == dir // "/gone.docx", 'a missing file is handed over as given')
    call check(ui_instance_claim("app", none, socket=sock), 'a start without files goes on beside it')

    exe = ui_executable_path()
    call check(len(exe) > 0 .and. index(exe, "test_shell") > 0, 'the program knows its file')
#ifndef __APPLE__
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

    open (newunit=u, file=sock, status="old", iostat=k)
    if (k == 0) close (u, status="delete")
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

    function tmpdir() result(d)
        character(len=:), allocatable :: d
        character(len=512) :: buf
        integer :: n, u2
        call get_environment_variable("TMPDIR", buf, n)
        if (n == 0) buf = "/tmp"
        write (buf, '(a,a,i0)') trim(buf), "/fortui-shell-", getpid()
        d = trim(buf)
        call execute_command_line("mkdir -p " // d)
        open (newunit=u2, file=d // "/.keep", status="replace")
        close (u2, status="delete")
    end function tmpdir

    function real_dir(d) result(r)
        character(*), intent(in) :: d
        character(len=:), allocatable :: r
        character(len=1024) :: buf
        integer :: u2
        call execute_command_line("cd " // d // " && pwd -P > " // d // "/.pwd")
        open (newunit=u2, file=d // "/.pwd", status="old")
        read (u2, '(a)') buf
        close (u2, status="delete")
        r = trim(buf)
    end function real_dir

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', 'FAIL: ' // what
        end if
    end subroutine check

end program test_shell
