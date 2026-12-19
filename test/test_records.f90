program test_records
    !! The records hosts with their own controls (browser, AppKit) realize a
    !! frame from: a list of code says so, and a dialog's container has its
    !! whole rectangle.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_records, only: frame_records, RS, US
    implicit none
    type(fortui_context_t), pointer :: ctx
    character(len=:), allocatable :: buf
    character(len=16) :: lines(2)
    integer :: stat, used, sel, fails = 0

    lines = [character(16) :: "+ added", "- removed"]
    sel = 1
    call ui_init(headless_backend_t(), 800, 600, "records", stat=stat)
    call ui_frame_begin()
    if (list_box("diff", lines, sel, style=UI_CODE)) continue
    call modal_begin("ask", "Question", width=300.0, height=140.0)
    call text("Sure?")
    call modal_end()
    call ui_present()
    ctx => get_default_context()
    call frame_records(ctx%previous_frame, buf, used)
    call ui_shutdown()

    call check(field(record_with(US // "diff" // US), 11) == "5", &
        "a list of code carries the code style")
    call check(field(record_with("B" // US // "5" // US), 19) == "300.0" .and. &
        field(record_with("B" // US // "5" // US), 20) == "140.0", &
        "a dialog's container carries its width and height")
    if (fails > 0) error stop "records tests failed"
    print '(a)', "records: all checks passed"

contains

    function record_with(part) result(rec)
        !! The first record of the frame containing `part`.
        character(*), intent(in) :: part
        character(len=:), allocatable :: rec
        integer :: at, a, b
        rec = ""
        at = index(buf(1:used), part)
        if (at == 0) return
        a = index(buf(1:at), RS, back=.true.) + 1
        b = at + index(buf(at:used), RS) - 2
        rec = buf(a:b)
    end function record_with

    function field(rec, k) result(f)
        !! Field k (1-based) of a record.
        character(*), intent(in) :: rec
        integer, intent(in) :: k
        character(len=:), allocatable :: f
        integer :: n, a, b
        a = 1
        do n = 1, k - 1
            b = index(rec(a:), US)
            if (b == 0) then
                f = ""
                return
            end if
            a = a + b
        end do
        b = index(rec(a:), US)
        if (b == 0) then
            f = rec(a:)
        else
            f = rec(a:a + b - 2)
        end if
    end function field

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', "FAIL " // what
        end if
    end subroutine check

end program test_records
