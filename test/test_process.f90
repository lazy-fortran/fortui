program test_process
    !! Programs as asynchronous requests: output, errors, input, exit codes,
    !! working directory, cancellation of a program and its children, output
    !! that arrives over several frames, and programs run on the terminal.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_process
    implicit none
    integer :: fails = 0, stat, code, frames
    type(process_t) :: p
    character(len=:), allocatable :: out, err, big
    double precision :: t0
    logical :: saw_partial

    call ui_init(headless_backend_t(), 400, 300, 'process', stat=stat)

    call process_run([character(8) :: 'echo', 'hello', 'world'], out, code)
    call check(out == 'hello world' // achar(10) .and. code == 0, 'echo prints its arguments')

    call process_run([character(40) :: 'sh', '-c', 'echo out; echo err >&2; exit 3'], out, &
        code, errors=err)
    call check(out == 'out' // achar(10), 'standard output alone in output')
    call check(err == 'err' // achar(10), 'standard error alone in errors')
    call check(code == 3, 'the exit code arrives')

    big = repeat('0123456789abcdef', 65536)
    call process_run([character(4) :: 'cat'], out, code, input=big)
    call check(out == big, 'a megabyte of input comes back through cat')

    call process_run([character(4) :: 'cat'], out, code)
    call check(out == '' .and. code == 0, 'without input the program reads an empty stdin')

    call process_run([character(4) :: 'pwd'], out, code, cwd='/')
    call check(out == '/' // achar(10), 'the program runs in the given directory')

    ! A program asking for a password on the terminal would stop the client.
    ! (macOS ps reports no sessions, so Python asks the kernel.)
    call process_run([character(80) :: 'python3', '-c', &
        'import os; print(os.getsid(0) != os.getsid(os.getppid()))'], out, code)
    call check(code == 0 .and. out == 'True' // achar(10), 'a program runs in its own session')

    call process_start(p, [character(32) :: 'fortui-no-such-program'])
    call check(p%status == PROCESS_FAILED .and. len(p%message) > 0, &
        'a program that does not exist fails to start')

    ! A program that writes, waits and writes again: frames see the first part
    ! before the end.
    call process_start(p, [character(40) :: 'sh', '-c', 'echo a; sleep 0.3; echo b'])
    t0 = ui_time()
    saw_partial = .false.
    frames = 0
    do while (ui_time() - t0 < 10d0)
        call ui_frame_begin()
        frames = frames + 1
        if (process_poll(p)) exit
        if (p%output == 'a' // achar(10)) saw_partial = .true.
        call ui_present()
    end do
    call ui_present()
    call check(p%status == PROCESS_DONE .and. p%output == 'a' // achar(10) // 'b' // achar(10), &
        'polling in frames collects all output')
    call check(saw_partial, 'output arrives while the program runs')

    ! Cancelling ends the program and the children it started.
    t0 = ui_time()
    call process_start(p, [character(40) :: 'sh', '-c', 'sleep 30 & sleep 30; wait'])
    call process_cancel(p)
    call check(p%status == PROCESS_CANCELLED .and. ui_time() - t0 < 5d0, &
        'cancel ends a program and its children at once')

    ! One that is asked to end can still clean up, but not refuse.
    call process_start(p, [character(96) :: 'sh', '-c', &
        "trap 'echo cleaned; exit 4' TERM; echo on; while :; do sleep 0.05; done"])
    call wait_for_output()
    call process_cancel(p)
    call check(p%output == 'on' // achar(10) // 'cleaned' // achar(10), 'a cancelled program cleans up')
    t0 = ui_time()
    call process_start(p, [character(96) :: 'sh', '-c', &
        "trap '' TERM; echo on; while :; do sleep 0.05; done"])
    call wait_for_output()
    call process_cancel(p)
    call check(p%status == PROCESS_CANCELLED .and. ui_time() - t0 < 8d0, &
        'one that refuses to end is stopped')

    call process_run([character(8) :: './sh', '-c', 'pwd'], out, code, cwd='/bin')
    call check(code == 0 .and. index(out, 'bin') > 0, 'a program named from its own directory')

    call ui_run_external([character(8) :: 'true'], code)
    call check(code == 0, 'a program on the terminal returns its exit code')
    call ui_run_external([character(8) :: 'false'], code)
    call check(code == 1, 'a failing program on the terminal returns 1')
    call ui_run_external([character(32) :: 'fortui-no-such-program'], code)
    call check(code == 127, 'a missing program on the terminal returns 127')
    call check(.not. ui_should_close(), 'the backend runs on after the program')

    call ui_shutdown()
    if (fails > 0) error stop 'process tests failed'
    print '(a)', ' fortui process tests passed'

contains

    subroutine wait_for_output()
        double precision :: start
        start = ui_time()
        do while (p%output == '' .and. ui_time() - start < 10d0)
            call ui_frame_begin()
            if (process_poll(p)) exit
            call ui_present()
        end do
        call ui_present()
    end subroutine wait_for_output

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', 'FAIL ' // what
        end if
    end subroutine check

end program test_process
