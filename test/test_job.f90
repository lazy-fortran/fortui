module test_job_work
    !! A job's work and wake-up: the work waits until the caller says go, so
    !! it can only finish when job_start returned before it ran.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_int, c_f_pointer
    use, intrinsic :: iso_fortran_env, only: int64
    implicit none
    type :: sum_t
        integer(int64) :: n = 0, total = -1
        logical :: saw_go = .false.
    end type sum_t
    logical, volatile :: go = .false.
    integer, volatile :: wakes = 0
contains
    integer(c_int) function add_up(data) bind(c)
        type(c_ptr), value :: data
        type(sum_t), pointer :: s
        integer(int64) :: k, t0, t1, rate
        call c_f_pointer(data, s)
        call system_clock(t0, rate)
        do
            if (go) exit
            call system_clock(t1)
            if (t1 - t0 > 2 * rate) exit
        end do
        s%saw_go = go
        s%total = 0
        do k = 1, s%n
            s%total = s%total + k
        end do
        add_up = 0
    end function add_up

    subroutine woken() bind(c)
        wakes = wakes + 1
    end subroutine woken
end module test_job_work

program test_job
    !! Jobs: the work runs on its own thread while the caller goes on, its
    !! result is there once it is done, and the wake-up comes once.
    use, intrinsic :: iso_c_binding, only: c_loc, c_funloc, c_null_funptr
    use fortui, only: job_t, job_start, job_running, job_done, job_wait
    use test_job_work
    implicit none
    type(job_t) :: job
    type(sum_t), target :: s
    integer :: fails = 0, k

    call check(job_done(job) .and. .not. job_running(job), 'a job never started is done')
    s%n = 1000
    call job_start(job, c_funloc(add_up), c_loc(s), c_funloc(woken))
    call check(job_running(job), 'a started job runs')
    go = .true.
    do k = 1, 2000000000
        if (job_done(job)) exit
    end do
    call check(job_done(job), 'the job finishes')
    call job_wait(job)
    call check(.not. job_running(job), 'a job waited for is freed')
    call check(s%saw_go, 'the work ran while the caller went on')
    call check(s%total == 500500, 'the work left its result')
    call check(wakes == 1, 'the event loop is woken once')

    ! waiting without polling, and a null wake-up
    go = .true.
    s%n = 10
    call job_start(job, c_funloc(add_up), c_loc(s), c_null_funptr)
    call job_wait(job)
    call check(s%total == 55 .and. wakes == 1, 'job_wait waits for the result')

    if (fails > 0) error stop 1
    print '(a)', 'jobs: all checks passed'
contains
    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(2a)', 'FAIL: ', what
        end if
    end subroutine check
end program test_job
