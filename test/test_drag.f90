module drag_desktop
    use fortui_backend_headless, only: headless_backend_t
    implicit none
    type, extends(headless_backend_t) :: desktop_t
        !! Carries everything itself, like a window inside fortdesk.
        integer :: kind = 0
        character(len=:), allocatable :: text
    contains
        procedure :: drag => take
    end type desktop_t
contains
    logical function take(self, kind, text) result(is_carried)
        class(desktop_t), intent(inout) :: self
        integer, intent(in) :: kind
        character(*), intent(in) :: text
        self%kind = kind
        self%text = text
        is_carried = .true.
    end function take
end module drag_desktop

program test_drag
    !! A text pulled from one canvas to another of the same window, and what a
    !! desktop reports that carries it between windows: only the canvas below
    !! the pointer hears of it, once.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use drag_desktop, only: desktop_t
    use fortui_context, only: get_default_context, fortui_context_t
    use fortui_input, only: input_drag_over
    use fortui_testing, only: ui_inject_pointer, ui_inject_key, ui_inject_drop
    implicit none
    type(canvas_events_t) :: left, right
    type(fortui_context_t), pointer :: ctx
    integer :: stat, failures

    failures = 0
    call ui_init(headless_backend_t(), 400, 200, "drag", stat=stat)
    call ui_set_window_margin(0.0)
    call frame(20.0, 50.0, .false.)
    call ui_drag(UI_DRAG_TEXT, "without a button")
    call frame(300.0, 60.0, .false.)
    call check(right%dropped == 0 .and. right%drag_over == 0, "nothing without a pressed button")

    call frame(20.0, 50.0, .true.)
    call ui_drag(UI_DRAG_TEXT, "a text")
    call frame(300.0, 60.0, .true.)
    call check(right%drag_over == UI_DRAG_TEXT .and. left%drag_over == 0, "the canvas below hears of it")
    call check(right%dropped == 0, "and gets nothing yet")
    call frame(301.0, 61.0, .false.)
    call check(right%dropped == UI_DRAG_TEXT .and. left%dropped == 0, "it gets the text")
    if (right%dropped > 0) call check(right%drop_text == "a text" .and. right%local_x == 101.0, "in its place")
    call frame(301.0, 61.0, .false.)
    call check(right%dropped == 0 .and. right%drag_over == 0, "once")

    call frame(20.0, 50.0, .true.)
    call ui_drag(UI_DRAG_FILES, "/a")
    call frame(300.0, 60.0, .true.)
    call check(right%drag_over == UI_DRAG_FILES, "files as well")
    call ui_inject_key(KEY_ESCAPE)
    call frame(300.0, 60.0, .true.)
    call check(right%drag_over == 0, "Escape gives them up")
    call frame(300.0, 60.0, .false.)
    call check(right%dropped == 0, "so nothing arrives")
    call ui_shutdown()

    call ui_init(desktop_t(), 400, 200, "drag", stat=stat)
    call ui_set_window_margin(0.0)
    call frame(20.0, 50.0, .false.)
    call frame(20.0, 50.0, .true.)
    call ui_drag(UI_DRAG_TEXT, "carried")
    ctx => get_default_context()
    select type (desktop => ctx%backend)
    type is (desktop_t)
        call check(desktop%kind == UI_DRAG_TEXT .and. desktop%text == "carried", "the desktop gets the text")
    end select
    call frame(300.0, 60.0, .true.)
    call frame(300.0, 60.0, .false.)
    call check(right%drag_over == 0 .and. right%dropped == 0, "which alone says where it is")
    call input_drag_over(ctx%input, 310.0, 70.0, UI_DRAG_FILES)
    call compose()
    call check(right%drag_over == UI_DRAG_FILES .and. right%local_x == 110.0 .and. left%drag_over == 0, "files from elsewhere")
    call input_drag_over(ctx%input, 0.0, 0.0, UI_DRAG_NOTHING)
    call compose()
    call check(right%drag_over == 0 .and. .not. (right%hovered .or. left%hovered), "leave the window")
    call ui_inject_drop(320.0, 80.0, UI_DRAG_FILES, "/b")
    call compose()
    call check(right%dropped == UI_DRAG_FILES .and. left%dropped == 0, "or come in")
    if (right%dropped > 0) call check(right%drop_text == "/b" .and. right%local_y == 80.0, "with their paths")
    call ui_shutdown()
    if (failures > 0) error stop "drag tests failed"
    print *, "fortui drag tests passed"

contains

    subroutine frame(x, y, down)
        real, intent(in) :: x, y
        logical, intent(in) :: down
        call ui_inject_pointer(x, y, down)
        call compose()
    end subroutine frame

    subroutine compose()
        call ui_frame_begin()
        call row_begin(0.0)
        call canvas_begin("left", canvas_view_t(), left, width=200.0, height=200.0)
        call canvas_end()
        call canvas_begin("right", canvas_view_t(), right, width=200.0, height=200.0)
        call canvas_end()
        call row_end()
        call ui_present()
    end subroutine compose

    subroutine check(ok, what)
        logical, intent(in) :: ok
        character(*), intent(in) :: what
        if (ok) return
        failures = failures + 1
        print *, "failed: ", what
    end subroutine check
end program test_drag
