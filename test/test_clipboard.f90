program test_clipboard
    !! Text and HTML on the clipboard: both read back, and text alone clears
    !! the HTML of an earlier copy.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    implicit none
    integer :: stat, fails = 0
    call ui_init(headless_backend_t(), 200, 100, 'clip', stat=stat)
    call ui_clipboard_set("Grüße", html="<p><b>Grüße</b></p>")
    call check(ui_clipboard_text() == "Grüße", 'the text of a copy with HTML')
    call check(ui_clipboard_html() == "<p><b>Grüße</b></p>", 'its HTML')
    call ui_clipboard_set("plain")
    call check(ui_clipboard_text() == "plain" .and. len(ui_clipboard_html()) == 0, &
        'a copy of text alone has no HTML')
    call ui_shutdown()
    if (fails > 0) error stop 1
    print '(a)', 'clipboard: all checks passed'
contains
    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (.not. ok) then
            fails = fails + 1
            print '(a)', 'FAIL: ' // what
        end if
    end subroutine check
end program test_clipboard
