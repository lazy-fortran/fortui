module test_net_fake
    !! A transport whose outcomes the test decides.
    use fortui_net_transport
    implicit none
    private
    type, extends(net_transport_t), public :: fake_transport_t
        integer :: started = 0, cancelled = 0, last_id = 0
        integer :: streams = 0
        character(:), allocatable :: last_url, last_method, last_body, last_type
        logical :: finish = .false.
        integer :: messages = 0
    contains
        procedure :: start => fake_start
        procedure :: take => fake_take
        procedure :: next_message => fake_next
        procedure :: cancel => fake_cancel
        procedure :: wakes => fake_wakes
    end type fake_transport_t
contains
    logical function fake_start(self, id, method, url, body, content_type, stream, headers, again)
        class(fake_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        character(*), intent(in) :: method, url, body, content_type, headers
        logical, intent(in) :: stream, again
        fake_start = index(url, 'refuse') == 0
        if (.not. fake_start) return
        self%started = self%started + 1
        if (stream) self%streams = self%streams + 1
        self%last_type = content_type
        self%last_id = id
        self%last_url = url
        self%last_method = method
        self%last_body = body
    end function fake_start
    subroutine fake_take(self, id, status, code, body, message)
        class(fake_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        integer, intent(out) :: status, code
        character(:), allocatable, intent(out) :: body, message
        status = NET_PENDING
        code = 0
        body = ''
        message = ''
        if (.not. self%finish .or. id /= self%last_id) return
        status = NET_DONE
        code = 200
        body = 'echo ' // self%last_body
        self%finish = .false.
    end subroutine fake_take
    subroutine fake_next(self, id, status, data, got)
        class(fake_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        integer, intent(out) :: status
        character(:), allocatable, intent(out) :: data
        logical, intent(out) :: got
        status = NET_OPEN
        got = self%messages > 0 .and. id == self%last_id
        data = ''
        if (got) then
            data = 'message ' // achar(48 + self%messages)
            self%messages = self%messages - 1
        end if
    end subroutine fake_next
    subroutine fake_cancel(self, id)
        class(fake_transport_t), intent(inout) :: self
        integer, intent(in) :: id
        if (id > 0) self%cancelled = self%cancelled + 1
    end subroutine fake_cancel
    logical function fake_wakes(self)
        class(fake_transport_t), intent(in) :: self
        fake_wakes = self%started >= 0
    end function fake_wakes
end module test_net_fake

module test_net_wake
    !! A waker that counts its calls, as a host's event loop would wake.
    use iso_c_binding, only: c_int
    implicit none
    integer(c_int), volatile :: wakes = 0
contains
    subroutine count_wake() bind(C)
        wakes = wakes + 1
    end subroutine count_wake
end module test_net_wake

module test_net_server
    !! A tiny HTTP server in a thread, for the socket transport.
    use, intrinsic :: iso_c_binding, only: c_ptr, c_null_ptr, c_associated
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_network, only: connection_t, listener_t, network_accept, network_close, &
        network_listen, network_receive, network_send
    use fortstd_parallel, only: background_t, background_start, background_wait
    use fortstd_status, only: status_t
    use fortstd_system, only: time_sleep
    implicit none
    private
    public :: serve_in_background, wait_for_server

    character(len=2), parameter :: CRLF = achar(13) // achar(10)
    integer(int64), parameter :: MILLISECOND = 1000000_int64
    type(background_t), save :: background
    type(listener_t), save :: listener

contains

    subroutine serve_in_background(port)
        !! Answers requests at a free port of this computer until GET /quit:
        !! /len (Content-Length), /chunk (chunked), /events (two events slowly),
        !! /chat (events answering a POST with a bearer key, else 401), /hdr
        !! (the X-Test header echoed), /continue (after an interim answer).
        integer, intent(out) :: port
        type(status_t) :: status
        call network_listen(listener, 0, status)
        if (.not. status%ok()) error stop "no port"
        port = listener%port
        call background_start(background, serve, c_null_ptr)
    end subroutine serve_in_background

    subroutine wait_for_server()
        call background_wait(background)
    end subroutine wait_for_server

    recursive subroutine serve(context)
        type(c_ptr), intent(in) :: context
        type(connection_t) :: c
        type(status_t) :: status
        character(:), allocatable :: req, part
        if (c_associated(context)) return
        do
            call network_accept(c, listener, status)
            if (.not. status%ok()) error stop "accept failed"
            req = ''
            do while (index(req, CRLF // CRLF) == 0)
                call network_receive(c, part, status)
                if (len(part) == 0) exit
                req = req // part
            end do
            if (index(req, 'GET /len ') == 1) then
                call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Content-Length: 5' // CRLF // CRLF // 'hello')
            else if (index(req, 'POST /chunk ') == 1) then
                call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Transfer-Encoding: chunked' // CRLF // CRLF // '3' // CRLF)
                call time_sleep(30 * MILLISECOND)
                call put(c, 'abc' // CRLF // '4' // CRLF // body_of(req) // CRLF // '0' // CRLF // CRLF)
            else if (index(req, 'POST /created ') == 1) then
                call put(c, 'HTTP/1.1 201 Created' // CRLF // 'Location: /jobs/7' // CRLF // &
                    'Content-Type: text/xml' // CRLF // 'Content-Length: 0' // CRLF // CRLF)
            else if (index(req, 'POST /chat ') == 1) then
                if (index(req, 'Authorization: Bearer k1' // CRLF) > 0) then
                    call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Content-Type: text/event-stream' // CRLF // CRLF // &
                        'data: a' // achar(10) // achar(10))
                    call time_sleep(30 * MILLISECOND)
                    call put(c, 'data: b' // achar(10) // achar(10) // 'data: [DONE]' // achar(10) // achar(10))
                else
                    call put(c, 'HTTP/1.1 401 Unauthorized' // CRLF // 'Content-Length: 6' // CRLF // CRLF // &
                        'no key')
                end if
            else if (index(req, 'GET /hdr ') == 1) then
                call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Content-Length: 2' // CRLF // CRLF // &
                    req(index(req, 'X-Test: ') + 8:index(req, 'X-Test: ') + 9))
            else if (index(req, 'GET /events ') == 1) then
                call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Content-Type: text/event-stream' // CRLF // CRLF // &
                    ': hello' // achar(10) // achar(10) // 'data: one' // achar(10) // achar(10))
                call time_sleep(50 * MILLISECOND)
                call put(c, 'data: two' // achar(10) // achar(10))
                call time_sleep(50 * MILLISECOND)
            else if (index(req, 'GET /continue ') == 1) then
                call put(c, 'HTTP/1.1 100 Continue' // CRLF // CRLF // 'HTTP/1.1 200 OK' // CRLF // &
                    'Content-Length: 2' // CRLF // CRLF // 'go')
            else if (index(req, 'GET /quit ') == 1) then
                call put(c, 'HTTP/1.1 200 OK' // CRLF // 'Content-Length: 0' // CRLF // CRLF)
                call network_close(c, status)
                call network_close(listener, status)
                return
            else
                call put(c, 'HTTP/1.1 404 Not Found' // CRLF // 'Content-Length: 0' // CRLF // CRLF)
            end if
            call network_close(c, status)
        end do
    end subroutine serve

    function body_of(req) result(b)
        character(*), intent(in) :: req
        character(:), allocatable :: b
        b = req(index(req, CRLF // CRLF) + 4:)
    end function body_of

    subroutine put(c, text)
        type(connection_t), intent(in) :: c
        character(*), intent(in) :: text
        type(status_t) :: ignored
        call network_send(c, text, ignored)
    end subroutine put

end module test_net_server

program test_net
    !! The network service: owned requests and streams through the runtime
    !! (a transport the test controls), and the socket transport against a
    !! server in a thread.
    use iso_c_binding, only: c_null_funptr, c_funloc
    use iso_fortran_env, only: int64
    use fortstd_system, only: time_sleep
    use test_net_wake, only: wakes, count_wake
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_net, only: net_use, net_resolve
    use fortui_net_system, only: system_transport
    use fortui_ipp, only: ipp_get
    use fortui_http_client, only: http_request, http_response_t
    use test_net_fake
    use test_net_server
    implicit none
    integer :: fails = 0, stat, port, i, n
    type(net_request_t) :: req, req2
    type(net_stream_t) :: ev
    type(fake_transport_t) :: fake
    type(http_response_t) :: resp
    character(:), allocatable :: data, got, strings, error

    call ui_init(headless_backend_t(), 300, 200, 'net', stat=stat)
    call net_fetch(req, 'http://example.org/')
    call check(req%status == NET_UNSUPPORTED .and. len(req%message) > 0, 'no transport: unsupported')
    call check(ui_url_param('site') == '', 'no address parameters on a native host')

    call net_use(fake)
    call net_fetch(req, '/api/op?from=3', body='op line')
    call check(req%status == NET_PENDING, 'a started request is pending')
    call check(.not. net_poll(req), 'not finished while the host works')
    call set_finish()
    call check(net_poll(req) .and. req%status == NET_DONE .and. req%code == 200 .and. &
        req%body == 'echo op line', 'finished once with code and body')
    call check(.not. net_poll(req), 'a finished request is reported once')

    call net_fetch(req, '/a')
    call net_fetch(req2, '/b')
    call net_cancel(req)
    call check(req%status == NET_CANCELLED, 'cancel marks the request')
    call net_fetch(req, 'http://refuse/')
    call check(req%status == NET_UNSUPPORTED, 'a refused URL is unsupported')

    call net_set_base('http://127.0.0.1:4190/')
    call check(net_resolve('/api/log') == 'http://127.0.0.1:4190/api/log' .and. &
        net_resolve('x') == 'http://127.0.0.1:4190/x' .and. net_resolve('http://o/p') == 'http://o/p', &
        'relative URLs resolve against the base')

    call net_stream_open(ev, '/api/events')
    call set_messages(2)
    n = 0
    do while (net_stream_next(ev, data))
        n = n + 1
    end do
    call check(n == 2 .and. data == '' .and. ev%status == NET_OPEN, 'stream messages until none is left')
    call net_stream_close(ev)
    call check(ev%status == NET_CANCELLED, 'a closed stream is cancelled')

    ! The socket transport against a real server.
    call serve_in_background(port)
    call net_use(system_transport(c_null_funptr))
    call net_set_base('http://127.0.0.1:' // itoa(port))
    call net_fetch(req, '/len')
    call wait_for(req)
    call check(req%status == NET_DONE .and. req%code == 200 .and. req%body == 'hello', &
        'socket: Content-Length answer')
    call net_fetch(req, '/chunk', body='wxyz')
    call wait_for(req)
    call check(req%status == NET_DONE .and. req%body == 'abcwxyz', 'socket: chunked answer to a POST')
    call net_fetch(req, '/missing')
    call wait_for(req)
    call check(req%status == NET_DONE .and. req%code == 404, 'socket: an error status is an answer')
    call net_stream_open(ev, '/events')
    got = ''
    do i = 1, 400
        do while (net_stream_next(ev, data))
            got = got // data // ';'
        end do
        if (got == 'one;two;') exit
        call time_sleep(5000000_int64)
    end do
    call check(got == 'one;two;', 'socket: event stream messages, got "' // got // '"')
    call net_stream_close(ev)
    ! A model's streamed answer: a POST with a key, events, then the end
    ! without connecting again; without the key the reason in the answer.
    call net_stream_open(ev, '/chat', body='{}', headers='Authorization: Bearer k1' // achar(13) // achar(10))
    got = ''
    do i = 1, 400
        do while (net_stream_next(ev, data))
            got = got // data // ';'
        end do
        if (ev%status == NET_DONE .or. ev%status == NET_FAILED) exit
        call time_sleep(5000000_int64)
    end do
    call check(got == 'a;b;[DONE];' .and. ev%status == NET_DONE, &
        'socket: a POST stream ends after its events, got "' // got // '"')
    call net_stream_open(ev, '/chat', body='{}')
    do i = 1, 400
        do while (net_stream_next(ev, data))
        end do
        if (ev%status == NET_DONE .or. ev%status == NET_FAILED) exit
        call time_sleep(5000000_int64)
    end do
    call check(ev%status == NET_FAILED .and. index(ev%message, '401') > 0 .and. index(ev%message, 'no key') > 0, &
        'socket: a refused stream reports the answer, got "' // ev%message // '"')
    call net_fetch(req, '/hdr', headers='X-Test: ok' // achar(13) // achar(10))
    call wait_for(req)
    call check(req%status == NET_DONE .and. req%body == 'ok', 'socket: request headers are sent')
    ! With a waker the host is woken when the answer can be read, without
    ! anybody looking at the request in the meantime.
    call net_use(system_transport(c_funloc(count_wake)))
    wakes = 0
    call net_fetch(req, '/len')
    do i = 1, 200
        if (wakes > 0) exit
        call time_sleep(2000000_int64)
    end do
    call check(wakes > 0, 'socket: the helper thread wakes the host')
    call wait_for(req)
    call check(req%status == NET_DONE .and. req%body == 'hello', 'socket: answer after the wake-ups')
    ! A printer's strings file, as the print dialog fetches it.
    call ipp_get('127.0.0.1', port, '/len', strings, error, 2000)
    call check(error == '' .and. strings == 'hello', 'ipp_get returns the file')
    ! Blocking requests for tools that may wait.
    call http_request('GET', 'http://127.0.0.1:' // itoa(port) // '/len', resp)
    call check(resp%error == '' .and. resp%code == 200 .and. resp%body == 'hello', &
        'blocking: Content-Length answer')
    call http_request('GET', 'http://127.0.0.1:' // itoa(port) // '/hdr', resp, &
        headers='X-Test: hi' // achar(13) // achar(10))
    call check(resp%code == 200 .and. resp%body == 'hi', 'blocking: request headers are sent')
    call http_request('POST', 'http://127.0.0.1:' // itoa(port) // '/chunk', resp, body='wxyz')
    call check(resp%code == 200 .and. resp%body == 'abcwxyz', 'blocking: chunked answer to a POST')
    call http_request('POST', 'http://127.0.0.1:' // itoa(port) // '/created', resp, &
        body='<x/>', content_type='text/xml')
    call check(resp%code == 201 .and. resp%location == '/jobs/7' .and. &
        resp%content_type == 'text/xml', 'blocking: status and headers of a created resource')
    call http_request('GET', 'http://127.0.0.1:' // itoa(port) // '/continue', resp)
    call check(resp%code == 200 .and. resp%body == 'go', 'an interim answer is skipped')
    ! A stream that closes connects again, also after others were cancelled.
    call net_use(system_transport(c_null_funptr, pause=0.02d0))
    call net_fetch(req, '/events')
    call net_cancel(req)
    call net_stream_open(ev, '/events')
    got = ''
    do i = 1, 400
        do while (net_stream_next(ev, data))
            got = got // data // ';'
        end do
        if (len(got) >= 16) exit
        call time_sleep(5000000_int64)
    end do
    call check(got == 'one;two;one;two;', 'socket: a closed stream connects again, got "' // got // '"')
    call net_stream_close(ev)
    call http_request('GET', 'http://127.0.0.1:' // itoa(port) // '/quit', resp)
    call wait_for_server()
    call http_request('GET', 'http://127.0.0.1:1/', resp, timeout_ms=2000)
    call check(resp%code == 0 .and. len(resp%error) > 0, 'blocking: refused connection fails')
    call http_request('GET', 'https://example.org/', resp)
    call check(resp%code == 0 .and. index(resp%error, 'TLS') > 0, 'blocking: https needs TLS')
    call net_fetch(req, 'http://127.0.0.1:1/')
    call wait_for(req)
    call check(req%status == NET_FAILED .and. len(req%message) > 0, 'socket: refused connection fails')
    call net_fetch(req, 'https://example.org/')
    call check(req%status == NET_UNSUPPORTED, 'socket: https is refused without TLS')

    if (fails > 0) error stop 1
    print '(a)', 'test_net: all passed'

contains

    subroutine wait_for(r)
        type(net_request_t), intent(inout) :: r
        integer :: k
        do k = 1, 1000
            if (net_poll(r)) return
            if (r%status /= NET_PENDING) return
            call time_sleep(2000000_int64)
        end do
    end subroutine wait_for

    subroutine set_finish()
        !! Reach the installed copy of the fake transport through a fresh one.
        type(fake_transport_t) :: f
        f = fake
        f%finish = .true.
        f%last_id = req%id
        f%last_body = 'op line'
        call net_use(f)
    end subroutine set_finish

    subroutine set_messages(k)
        integer, intent(in) :: k
        type(fake_transport_t) :: f
        f%messages = k
        f%last_id = ev%id
        call net_use(f)
    end subroutine set_messages

    function itoa(k) result(t)
        integer, intent(in) :: k
        character(:), allocatable :: t
        character(len=12) :: b
        write (b, '(i0)') k
        t = trim(b)
    end function itoa

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            print '(a)', 'FAIL ' // what
            fails = fails + 1
        end if
    end subroutine check

end program test_net
