module fortui_net_system
    !! Network transport for native hosts: plain HTTP over the connections of
    !! fortstd. Each request has a thread that looks up the name, connects,
    !! sends and receives, so a frame never waits. The thread wakes the host
    !! when there is something to take; without a waker the runtime looks again
    !! every few hundredths of a second. HTTPS needs TLS, which this transport
    !! lacks: such URLs are refused.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_funptr, c_null_funptr, c_associated, &
        c_f_pointer, c_f_procpointer, c_loc
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_network, only: connection_t, network_connect, network_close
    use fortstd_parallel, only: background_t, background_start, background_done, &
        background_wait, lock_t, lock_take, lock_give
    use fortstd_program, only: queue_t, event_t, queue_open, queue_close, queue_read, &
        queue_write, queue_remove, queue_wait, queue_wake, EVENT_NONE, EVENT_DATA, EVENT_CLOSED
    use fortstd_status, only: status_t
    use fortui_net_transport
    use fortui_http
    implicit none
    private

    abstract interface
        subroutine wake_t() bind(c)
        end subroutine wake_t
    end interface

    !! The thread alone uses the queue. What stands below the lock both use.
    type :: exchange_t
        type(background_t) :: background
        type(queue_t) :: queue
        procedure(wake_t), pointer, nopass :: wake => null()
        character(:), allocatable :: host, url, request
        character(len=5) :: port_text = ""
        integer :: port = 0
        logical :: is_stream = .false., connects_again = .false.
        integer(int64) :: pause = 0
        type(lock_t) :: lock
        integer :: status = NET_PENDING, code = 0
        character(:), allocatable :: body       ! of a stream: what was not taken yet
        character(:), allocatable :: message
        logical :: is_cancelled = .false.
    end type exchange_t

    type :: conn_t
        integer :: id = 0       ! 0: cancelled or taken, until its thread has ended
        type(exchange_t), pointer :: x => null()
        type(sse_reader_t) :: events
    end type conn_t

    type, extends(net_transport_t), public :: system_transport_t
        type(conn_t), allocatable :: c(:)
        type(c_funptr) :: waker = c_null_funptr
        double precision :: pause = 2d0
    contains
        procedure :: start => system_start
        procedure :: take => system_take
        procedure :: next_message => system_next
        procedure :: cancel => system_cancel
        procedure :: wakes => system_wakes
    end type system_transport_t

    public :: system_transport

    integer, parameter :: ANSWER = 1, REQUEST_SENT = 2
    integer(int64), parameter :: SECOND = 1000000000_int64

contains

    function system_transport(waker, pause) result(t)
        !! A transport that wakes the host through `waker` (a backend's waker,
        !! possibly null). A closed event stream connects again after `pause`
        !! seconds, 2 as browsers do.
        type(c_funptr), intent(in) :: waker
        double precision, intent(in), optional :: pause
        type(system_transport_t) :: t
        allocate (t%c(0))
        t%waker = waker
        if (present(pause)) t%pause = pause
    end function system_transport

    logical function system_wakes(self)
        class(system_transport_t), intent(in) :: self
        system_wakes = c_associated(self%waker)
    end function system_wakes

    logical function system_start(self, id, method, url, body, content_type, stream, headers, again) &
            result(started)
        class(system_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        character(*), intent(in) :: method, url, body, content_type, headers
        logical, intent(in) :: stream, again
        type(http_url_t) :: u
        type(status_t) :: status
        type(exchange_t), pointer :: x
        integer :: k
        started = .false.
        u = http_parse_url(url)
        if (.not. u%ok) return
        if (u%scheme /= 'http') return
        allocate (x)
        call queue_open(x%queue, status)
        if (.not. status%ok()) then
            deallocate (x)
            return
        end if
        x%host = u%host
        x%port = u%port
        write (x%port_text, '(i0)') u%port
        x%url = url
        call http_write_request(x%request, method, u, body, content_type, stream, headers)
        x%is_stream = stream
        x%connects_again = stream .and. again
        x%pause = int(self%pause * SECOND, int64)
        x%body = ''
        x%message = ''
        if (c_associated(self%waker)) call c_f_procpointer(self%waker, x%wake)
        k = free_place(self)
        self%c(k)%id = id
        self%c(k)%x => x
        self%c(k)%events%pending = ''
        call background_start(x%background, attend, c_loc(x))
        started = .true.
    end function system_start

    integer function free_place(self) result(place)
        !! Ended threads of cancelled requests are cleared away on the way.
        class(system_transport_t), intent(inout) :: self
        type(conn_t), allocatable :: grown(:)
        integer :: k
        place = 0
        do k = size(self%c), 1, -1
            call clear(self%c(k))
            if (.not. associated(self%c(k)%x)) place = k
        end do
        if (place > 0) return
        place = size(self%c) + 1
        allocate (grown(size(self%c) + 4))
        grown(1:size(self%c)) = self%c
        call move_alloc(grown, self%c)
    end function free_place

    subroutine clear(c)
        type(conn_t), intent(inout) :: c
        type(status_t) :: ignored
        if (c%id /= 0 .or. .not. associated(c%x)) return
        if (.not. background_done(c%x%background)) return
        call background_wait(c%x%background)
        call queue_close(c%x%queue, ignored)
        deallocate (c%x)
    end subroutine clear

    integer function find(self, id)
        class(system_transport_t), intent(in) :: self
        integer, intent(in) :: id
        do find = size(self%c), 1, -1
            if (self%c(find)%id == id) return
        end do
    end function find

    subroutine system_take(self, id, status, code, body, message)
        class(system_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        integer, intent(out) :: status, code
        character(:), allocatable, intent(out) :: body, message
        integer :: k
        code = 0
        body = ''
        message = 'unknown request'
        status = NET_FAILED
        k = find(self, id)
        if (k == 0) return
        message = ''
        associate (x => self%c(k)%x)
            call lock_take(x%lock)
            status = x%status
            if (status == NET_DONE) then
                code = x%code
                call move_alloc(x%body, body)
            else if (status == NET_FAILED) then
                message = x%message
            end if
            call lock_give(x%lock)
        end associate
        if (status /= NET_PENDING) call release(self%c(k))
    end subroutine system_take

    subroutine system_next(self, id, status, data, got)
        class(system_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        integer, intent(out) :: status
        character(:), allocatable, intent(out) :: data
        logical, intent(out) :: got
        integer :: k
        got = .false.
        data = ''
        status = NET_FAILED
        k = find(self, id)
        if (k == 0) return
        associate (x => self%c(k)%x)
            call lock_take(x%lock)
            status = x%status
            if (len(x%body) > 0) then
                call sse_feed(self%c(k)%events, x%body)
                x%body = ''
            end if
            if (status == NET_FAILED) data = x%message
            call lock_give(x%lock)
        end associate
        if (status /= NET_FAILED) got = sse_next(self%c(k)%events, data)
        ! a stream has ended once every event is taken
        if (status == NET_DONE .and. got) status = NET_OPEN
        if (status == NET_FAILED .or. status == NET_DONE) call release(self%c(k))
    end subroutine system_next

    subroutine system_cancel(self, id)
        class(system_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        integer :: k
        k = find(self, id)
        if (k > 0) call release(self%c(k))
    end subroutine system_cancel

    subroutine release(c)
        !! Forgets the request. Its thread may still be connecting, so what it
        !! uses is cleared away later.
        type(conn_t), intent(inout) :: c
        type(status_t) :: ignored
        c%id = 0
        call lock_take(c%x%lock)
        c%x%is_cancelled = .true.
        call lock_give(c%x%lock)
        call queue_wake(c%x%queue, ignored)
        call clear(c)
    end subroutine release

    ! the thread

    recursive subroutine attend(context)
        !! One connection, and for a stream that was open further ones.
        type(c_ptr), intent(in) :: context
        type(exchange_t), pointer :: x
        logical :: was_open
        call c_f_pointer(context, x)
        was_open = .false.
        do
            call converse(x, was_open)
            if (.not. pauses(x, was_open)) exit
        end do
    end subroutine attend

    recursive logical function pauses(x, was_open)
        !! Whether to connect again, after the pause.
        type(exchange_t), intent(inout) :: x
        logical, intent(in) :: was_open
        type(event_t) :: event
        type(status_t) :: status
        pauses = .false.
        if (.not. (x%connects_again .and. was_open)) return
        do
            if (is_cancelled(x)) return
            call queue_wait(x%queue, event, status, x%pause)
            if (.not. status%ok()) return
            if (event%kind == EVENT_NONE) exit
        end do
        pauses = .true.
    end function pauses

    recursive logical function is_cancelled(x)
        type(exchange_t), intent(inout) :: x
        call lock_take(x%lock)
        is_cancelled = x%is_cancelled
        call lock_give(x%lock)
    end function is_cancelled

    recursive subroutine converse(x, was_open)
        !! Sends the request and receives the answer. `was_open` stays true from
        !! the first stream that the server accepted until it refuses one.
        type(exchange_t), intent(inout) :: x
        logical, intent(inout) :: was_open
        type(connection_t) :: connection
        type(http_reader_t) :: r
        type(event_t) :: event
        type(status_t) :: status, ignored
        logical :: has_ended
        call network_connect(connection, x%host, x%port, status, 30 * SECOND)
        if (.not. status%ok()) then
            call fail('cannot connect to ' // x%host // ':' // trim(x%port_text))
            return
        end if
        call http_reader_reset(r)
        call queue_read(x%queue, connection, ANSWER, status)
        if (status%ok()) call queue_write(x%queue, connection, x%request, REQUEST_SENT, status)
        has_ended = .not. status%ok()
        do while (.not. (has_ended .or. r%complete .or. r%failed))
            if (is_cancelled(x)) exit
            call queue_wait(x%queue, event, status)
            if (.not. status%ok()) exit
            ! an answer may come before the whole request was sent
            if (event%tag /= ANSWER) cycle
            if (event%kind == EVENT_DATA) call http_feed(r, event%text)
            if (event%kind == EVENT_CLOSED) then
                has_ended = .true.
                call http_finish(r)
            end if
            if (.not. (x%is_stream .and. r%head_done) .or. r%failed) cycle
            if (r%code == 200) then
                was_open = .true.
                call publish(NET_OPEN)
            else
                was_open = .false.
                ! the reason is in the body, which a stream that connects
                ! again does not wait for
                if (x%connects_again) exit
            end if
        end do
        call queue_remove(x%queue, ANSWER)
        call queue_remove(x%queue, REQUEST_SENT)
        call network_close(connection, ignored)

        if (x%is_stream .and. r%head_done .and. r%code /= 200) then
            block
                character(len=12) :: code
                write (code, '(i0)') r%code
                call fail('event stream answered ' // trim(code) // ': ' // x%url // &
                    trim(' ' // r%body(1:min(len(r%body), 300))))
            end block
        else if (x%is_stream .and. was_open .and. .not. x%connects_again) then
            call publish(NET_DONE)
        else if (x%is_stream) then
            call fail('event stream closed: ' // x%url)
        else if (r%complete) then
            call publish(NET_DONE)
        else if (r%failed .and. .not. has_ended) then
            call fail('malformed answer from ' // x%url)
        else if (r%head_done) then
            call fail('incomplete answer from ' // x%url)
        else
            call fail('connection lost: ' // x%url)
        end if

    contains

        subroutine publish(status)
            integer, intent(in) :: status
            logical :: is_new
            call lock_take(x%lock)
            is_new = status /= x%status .or. len(r%body) > 0
            x%status = status
            x%code = r%code
            if (x%is_stream) then
                x%body = x%body // r%body
                r%body = ''
            else
                call move_alloc(r%body, x%body)
            end if
            call lock_give(x%lock)
            if (is_new .and. associated(x%wake)) call x%wake()
        end subroutine publish

        subroutine fail(message)
            !! A stream that was open tries again later.
            character(*), intent(in) :: message
            call lock_take(x%lock)
            x%message = message
            x%status = NET_FAILED
            if (x%connects_again .and. was_open) x%status = NET_PENDING
            call lock_give(x%lock)
            if (associated(x%wake)) call x%wake()
        end subroutine fail
    end subroutine converse

end module fortui_net_system
