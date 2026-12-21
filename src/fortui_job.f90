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
    use, intrinsic :: iso_c_binding, only: c_ptr, c_funptr, c_null_ptr, c_int, c_associated
    implicit none
    private

    type, public :: job_t
        type(c_ptr) :: handle = c_null_ptr
    end type job_t

    public :: job_start, job_running, job_done, job_wait

    interface
        type(c_ptr) function c_job_start(work, data, wake) bind(c, name="fortui_job_start")
            import :: c_ptr, c_funptr
            type(c_funptr), value :: work, wake
            type(c_ptr), value :: data
        end function c_job_start
        integer(c_int) function c_job_done(job) bind(c, name="fortui_job_done")
            import :: c_ptr, c_int
            type(c_ptr), value :: job
        end function c_job_done
        subroutine c_job_join(job) bind(c, name="fortui_job_join")
            import :: c_ptr
            type(c_ptr), value :: job
        end subroutine c_job_join
    end interface

contains

    subroutine job_start(job, work, data, wake)
        !! work(data) on a new thread (at once where there is none); wake, a
        !! C function of no arguments or a null pointer, is called after it.
        type(job_t), intent(inout) :: job
        type(c_funptr), intent(in) :: work, wake
        type(c_ptr), intent(in) :: data
        call job_wait(job)
        job%handle = c_job_start(work, data, wake)
    end subroutine job_start

    logical function job_running(job)
        !! Started and not yet waited for.
        type(job_t), intent(in) :: job
        job_running = c_associated(job%handle)
    end function job_running

    logical function job_done(job)
        !! The work has returned (or was never started).
        type(job_t), intent(in) :: job
        job_done = c_job_done(job%handle) /= 0
    end function job_done

    subroutine job_wait(job)
        !! Waits for the work to return and frees the job.
        type(job_t), intent(inout) :: job
        if (.not. c_associated(job%handle)) return
        call c_job_join(job%handle)
        job%handle = c_null_ptr
    end subroutine job_wait

end module fortui_job
