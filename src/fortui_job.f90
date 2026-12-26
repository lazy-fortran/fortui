module fortui_job
    !! Work on a thread of its own, so that a frame never waits for it. The
    !! work is a bind(c) function of one c_ptr; the thread wakes the event
    !! loop when it returns, and a later frame takes the result:
    !!
    !!     call job_start(decode, worker, c_loc(input), ui_waker())
    !!     ...
    !!     if (job_done(decode)) then     ! the thread has returned
    !!         call job_wait(decode)      ! frees it; input holds the result
    !!     end if
    !!
    !! The work may touch only what it was given until it returns.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_funptr, c_null_ptr, c_int, c_associated, &
        c_f_pointer, c_f_procpointer, c_loc
    use fortstd_parallel, only: background_t, background_start, background_wait, lock_t, &
        lock_take, lock_give
    implicit none
    private

    abstract interface
        integer(c_int) function work_t(data) bind(c)
            import :: c_int, c_ptr
            type(c_ptr), value :: data
        end function work_t
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    type :: state_t
        type(background_t) :: background
        procedure(work_t), pointer, nopass :: work => null()
        procedure(wake_t), pointer, nopass :: wake => null()
        type(c_ptr) :: data = c_null_ptr
        type(lock_t) :: lock
        logical :: done = .false.
    end type state_t

    type, public :: job_t
        type(state_t), pointer, private :: state => null()
    end type job_t

    public :: job_start, job_running, job_done, job_wait

contains

    subroutine job_start(job, work, data, wake)
        !! work(data) on a new thread (at once where there is none); wake, a
        !! C function of no arguments or a null pointer, is called after it.
        type(job_t), intent(inout) :: job
        type(c_funptr), intent(in) :: work, wake
        type(c_ptr), intent(in) :: data
        call job_wait(job)
        allocate (job%state)
        call c_f_procpointer(work, job%state%work)
        if (c_associated(wake)) call c_f_procpointer(wake, job%state%wake)
        job%state%data = data
        call background_start(job%state%background, run, c_loc(job%state))
    end subroutine job_start

    recursive subroutine run(context)
        type(c_ptr), intent(in) :: context
        type(state_t), pointer :: state
        integer(c_int) :: ignored
        call c_f_pointer(context, state)
        ignored = state%work(state%data)
        ! first, since the frame that the wake-up draws asks for it
        call lock_take(state%lock)
        state%done = .true.
        call lock_give(state%lock)
        if (associated(state%wake)) call state%wake()
    end subroutine run

    logical function job_running(job)
        !! Started and not yet waited for.
        type(job_t), intent(in) :: job
        job_running = associated(job%state)
    end function job_running

    logical function job_done(job)
        !! The work has returned (or was never started).
        type(job_t), intent(in) :: job
        job_done = .true.
        if (.not. associated(job%state)) return
        call lock_take(job%state%lock)
        job_done = job%state%done
        call lock_give(job%state%lock)
    end function job_done

    subroutine job_wait(job)
        !! Waits for the work to return and frees the job.
        type(job_t), intent(inout) :: job
        if (.not. associated(job%state)) return
        call background_wait(job%state%background)
        deallocate (job%state)
    end subroutine job_wait

end module fortui_job
