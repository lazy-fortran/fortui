module fortui_http_client
    !! Blocking HTTP/1.1 requests for command-line tools and worker code that
    !! may wait: one connection per request, plain HTTP only (https fails
    !! without TLS). Bytes travel in character strings unchanged.
    use iso_c_binding, only: c_int, c_long, c_char, c_null_char
    use fortui_http, only: http_url_t, http_reader_t, http_parse_url, http_request_text, &
        http_reader_reset, http_feed, http_finish
    implicit none
    private

    type, public :: http_response_t
        !! Status code (0 when no answer arrived), body, Location and
        !! Content-Type headers, and an error message ("" on an answer).
        integer :: code = 0
        character(:), allocatable :: body, location, content_type, error
    end type http_response_t

    public :: http_request

    interface
        integer(c_int) function net_open(host, port, timeout_ms) bind(C, name="fortui_net_open")
            import :: c_int, c_char
            character(kind=c_char), intent(in) :: host(*)
            integer(c_int), value :: port, timeout_ms
        end function net_open
        integer(c_int) function net_send(fd, buf, n, timeout_ms) bind(C, name="fortui_net_send")
            import :: c_int, c_long, c_char
            integer(c_int), value :: fd, timeout_ms
            character(kind=c_char), intent(in) :: buf(*)
            integer(c_long), value :: n
        end function net_send
        integer(c_long) function net_recv(fd, buf, n, timeout_ms) bind(C, name="fortui_net_recv")
            import :: c_int, c_long, c_char
            integer(c_int), value :: fd, timeout_ms
            character(kind=c_char), intent(out) :: buf(*)
            integer(c_long), value :: n
        end function net_recv
        subroutine net_close(fd) bind(C, name="fortui_net_close")
            import :: c_int
            integer(c_int), value :: fd
        end subroutine net_close
    end interface

contains

    subroutine http_request(method, url, response, body, content_type, timeout_ms, headers)
        !! Sends method to url with an optional body and waits for the whole
        !! answer, at most timeout_ms (default 30 s) per network step.
        !! `headers`: further header lines "Name: value", each ended by CR LF.
        character(*), intent(in) :: method, url
        type(http_response_t), intent(out) :: response
        character(*), intent(in), optional :: body, content_type, headers
        integer, intent(in), optional :: timeout_ms
        type(http_url_t) :: u
        type(http_reader_t) :: r
        character(:), allocatable :: req
        character(len=65536) :: buf
        integer(c_int) :: fd, ms
        integer(c_long) :: k

        response%body = ''
        response%location = ''
        response%content_type = ''
        response%error = ''
        ms = 30000
        if (present(timeout_ms)) ms = int(timeout_ms, c_int)
        u = http_parse_url(url)
        if (.not. u%ok) then
            response%error = 'invalid URL ' // url
            return
        end if
        if (u%scheme /= 'http') then
            response%error = u%scheme // ' needs TLS, which this client lacks: ' // url
            return
        end if
        if (present(body)) then
            if (present(content_type)) then
                req = http_request_text(method, u, body, content_type, .false., hdr())
            else
                req = http_request_text(method, u, body, 'application/octet-stream', .false., hdr())
            end if
        else
            req = http_request_text(method, u, '', 'application/octet-stream', .false., hdr())
        end if
        fd = net_open(u%host // c_null_char, int(u%port, c_int), ms)
        if (fd < 0) then
            response%error = 'cannot connect to ' // u%host // ':' // itoa(u%port)
            return
        end if
        if (net_send(fd, req, int(len(req), c_long), ms) /= 0) then
            call net_close(fd)
            response%error = 'sending to ' // u%host // ' failed'
            return
        end if
        call http_reader_reset(r)
        do
            k = net_recv(fd, buf, int(len(buf), c_long), ms)
            if (k < 0) then
                call net_close(fd)
                response%error = 'receiving from ' // u%host // ' failed or timed out'
                return
            end if
            if (k == 0) then
                call http_finish(r)
                exit
            end if
            call http_feed(r, buf(1:k))
            if (r%complete .or. r%failed) exit
        end do
        call net_close(fd)
        if (r%failed .or. .not. r%complete) then
            response%error = 'malformed HTTP answer from ' // u%host
            return
        end if
        response%code = r%code
        call move_alloc(r%body, response%body)
        response%location = r%location
        response%content_type = r%content_type
    contains
        function hdr() result(h)
            character(:), allocatable :: h
            h = ''
            if (present(headers)) h = headers
        end function hdr
    end subroutine http_request

    function itoa(n) result(s)
        integer, intent(in) :: n
        character(:), allocatable :: s
        character(len=16) :: b
        write (b, '(i0)') n
        s = trim(b)
    end function itoa
end module fortui_http_client
