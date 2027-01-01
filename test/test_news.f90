program test_news
    !! ui_news says when what arrived needs no composition: keys for the canvas
    !! in front and the pointer moving over it, and nothing else.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_input, only: KEY_NONE
    use fortui_testing, only: ui_inject_press, ui_inject_pointer, ui_inject_wheel, ui_inject_resize, &
        ui_inject_secondary, ui_stats, ui_stats_t
    implicit none
    type(ui_stats_t) :: before, after
    type(ui_news_t) :: news
    type(canvas_view_t) :: view
    integer :: failures = 0, stat, composed = 0
    logical :: has_chord = .false., was_kept
    character(len=5) :: wanted = ""         ! the focus

    view%zoom = 0.5
    call ui_init(headless_backend_t(), 400, 300, "news", stat=stat)
    if (stat /= 0) error stop "no headless window"
    call ui_set_window_margin(0.0)
    call one_frame()
    call check(.not. was_kept, "the first frame is composed")
    wanted = "desk"
    call settle()

    call one_frame()
    call check(was_kept .and. size(news%keys) == 0, "nothing arrived, so the frame stays")
    before = ui_stats()
    call ui_inject_press(KEY_NONE, iachar("a"), 0)
    call one_frame()
    after = ui_stats()
    call check(was_kept .and. size(news%keys) == 1, "a key for the canvas needs no composition")
    if (size(news%keys) == 1) call check(news%keys(1)%code == iachar("a"), "and it is this key")
    call check(after%presents == before%presents, "and nothing is painted")
    call one_frame()
    call check(was_kept .and. size(news%keys) == 0, "a key comes only once")

    call ui_inject_pointer(100.0, 280.0, .false.)
    call settle()
    call ui_inject_pointer(100.0, 50.0, .false.)
    call one_frame()
    call check(.not. was_kept, "the pointer comes onto the canvas")
    call settle()
    call ui_inject_pointer(120.0, 60.0, .false.)
    call one_frame()
    call check(was_kept .and. news%has_moved, "the pointer moves over the canvas")
    call check(abs(news%x - 240.0) < 0.01 .and. abs(news%y - 120.0) < 0.01, "in the units of the canvas")
    call ui_inject_pointer(120.0, 280.0, .false.)
    call one_frame()
    call check(.not. was_kept, "the pointer leaves the canvas")
    call ui_inject_pointer(120.0, 60.0, .false.)
    call settle()
    call ui_inject_pointer(120.0, 60.0, .true.)
    call one_frame()
    call check(.not. was_kept, "a press is composed")
    call ui_inject_pointer(130.0, 60.0, .true.)
    call one_frame()
    call check(.not. was_kept, "so is dragging")
    call ui_inject_pointer(130.0, 60.0, .false.)
    call one_frame()
    call check(.not. was_kept, "and the release")
    call settle()
    call ui_inject_wheel(1.0)
    call one_frame()
    call check(.not. was_kept, "the wheel is composed")
    call settle()
    call ui_inject_secondary(130.0, 60.0)
    call one_frame()
    call check(.not. was_kept, "so is the other button")
    call settle()
    call ui_inject_resize(500, 300)
    call one_frame()
    call check(.not. was_kept, "and another size of the window")
    call settle()

    call ui_request_frame()
    call one_frame()
    call check(.not. was_kept, "a requested frame is composed")
    call settle()
    call ui_wake_after(0.0)
    call one_frame()
    call check(.not. was_kept, "so is one whose time has come")
    has_chord = .true.
    call ui_request_frame()
    call settle()
    call ui_inject_press(KEY_NONE, iachar("s"), MOD_CTRL)
    call one_frame()
    call check(.not. was_kept, "a shortcut of the program is composed")
    call settle()
    call ui_inject_press(KEY_NONE, iachar("s"), 0)
    call one_frame()
    call check(was_kept, "and remains one when frames stay")
    call ui_inject_press(KEY_NONE, iachar("s"), MOD_CTRL)
    call one_frame()
    call check(.not. was_kept, "also after them")
    wanted = "other"
    call ui_request_frame()
    call settle()
    call ui_inject_press(KEY_NONE, iachar("a"), 0)
    call one_frame()
    call check(.not. was_kept, "a key for another control is composed")
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "test_news: passed"

contains

    subroutine one_frame()
        call ui_frame_begin()
        news = ui_news("desk")
        was_kept = .false.
        if (news%is_small) was_kept = ui_keep_frame()
        if (.not. was_kept) call compose()
    end subroutine one_frame

    subroutine settle()
        !! Until nothing is left to compose.
        integer :: k
        do k = 1, 5
            call ui_frame_begin()
            call compose()
        end do
    end subroutine settle

    subroutine compose()
        composed = composed + 1
        call canvas_begin("desk", view, width=400.0, height=200.0, keyboard=.true., shortcuts=.true.)
        call canvas_end(view)
        if (button("other", "Other")) continue
        if (has_chord) then
            if (ui_shortcut("Ctrl+S")) continue
        end if
        if (wanted /= "") call ui_focus(trim(wanted))
        wanted = ""
        call ui_present()
    end subroutine compose

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check
end program test_news
