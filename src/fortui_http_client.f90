module fortui_http_client
    !! Blocking HTTP/1.1 requests for command-line tools and worker code that
    !! may wait: one connection per request, plain HTTP only (https fails
    !! without TLS). Bytes travel in character strings unchanged.
    use, intrinsic :: iso_fortran_env, only: int64
    use fortstd_network, only: connection_t, network_connect, network_connect_local, &
        network_send, network_receive, network_close
    use fortstd_status, only: status_t
    use fortui_http, only: http_url_t, http_reader_t, http_parse_url, http_write_request, &
        http_reader_reset, http_feed, http_finish
    implicit none
    private

    type, public :: http_response_t
        !! Status code (0 when no answer arrived), body, Location and
        !! Content-Type headers, and an error message ("" on an answer).
        integer :: code = 0
        character(:), allocatable :: body, location, content_type, error
    end type http_response_t

    public :: http_request, http_exchange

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
        character(:), allocatable :: content, kind, further, request
        integer :: ms

        response%body = ''
        response%location = ''
        response%content_type = ''
        ms = 30000
        if (present(timeout_ms)) ms = timeout_ms
        u = http_parse_url(url)
        if (.not. u%ok) then
            response%error = 'invalid URL ' // url
            return
        end if
        if (u%scheme /= 'http') then
            response%error = u%scheme // ' needs TLS, which this client lacks: ' // url
            return
        end if
        content = ''
        if (present(body)) content = body
        kind = 'application/octet-stream'
        if (present(body) .and. present(content_type)) kind = content_type
        further = ''
        if (present(headers)) further = headers
        call http_write_request(request, method, u, content, kind, .false., further)
        call http_exchange(u%host, u%port, request, response, ms)
    end subroutine http_request

    subroutine http_exchange(host, port, request, response, timeout_ms)
        !! Sends the finished `request` on a connection of its own and waits for
        !! the answer. A host that starts with "/" is the file of a program on
        !! this computer.
        character(*), intent(in) :: host, request
        integer, intent(in) :: port, timeout_ms
        type(http_response_t), intent(out) :: response
        type(http_reader_t) :: r
        type(connection_t) :: connection
        type(status_t) :: status, ignored
        character(:), allocatable :: text
        character(len=12) :: number
        integer(int64) :: limit

        response%body = ''
        response%location = ''
        response%content_type = ''
        response%error = ''
        limit = timeout_ms * 1000000_int64
        if (index(host, '/') == 1) then
            call network_connect_local(connection, host, status, limit)
            if (.not. status%ok()) response%error = 'cannot connect to ' // host
        else
            call network_connect(connection, host, port, status, limit)
            write (number, '(i0)') port
            if (.not. status%ok()) &
                response%error = 'cannot connect to ' // host // ':' // trim(number)
        end if
        if (.not. status%ok()) return
        call http_reader_reset(r)
        call network_send(connection, request, status, limit)
        if (.not. status%ok()) then
            response%error = 'sending to ' // host // ' failed'
        else
            do while (.not. (r%complete .or. r%failed))
                call network_receive(connection, text, status, limit)
                if (.not. status%ok()) then
                    response%error = 'receiving from ' // host // ' failed or timed out'
                    exit
                end if
                if (len(text) > 0) then
                    call http_feed(r, text)
                else
                    call http_finish(r)
                end if
            end do
        end if
        call network_close(connection, ignored)
        if (len(response%error) > 0) return
        if (r%failed) then
            response%error = 'malformed HTTP answer from ' // host
            return
        end if
        response%code = r%code
        call move_alloc(r%body, response%body)
        response%location = r%location
        response%content_type = r%content_type
    end subroutine http_exchange

end module fortui_http_client
