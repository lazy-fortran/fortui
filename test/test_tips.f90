program test_tips
    !! Tooltips where FortUI paints: when they show, where, and when not.
    !! Progress bars and the names of controls for assistive technology.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_html, only: ui_frame_html
    use fortui_paint, only: paint_list_t, paint_frame, PAINT_TEXT, PAINT_RECT
    use fortui_testing, only: ui_inject_pointer, ui_node_rect
    use fortui_theme, only: theme, theme_select
    implicit none
    character(len=6) :: names(2) = [character(6) :: "first", "second"]
    integer :: stat, choice = 1, level = 3, failures = 0
    logical :: dialog = .false., ok
    real :: x, y, w, h, at(2)

    call ui_init(headless_backend_t(), 400, 300, "tips", stat=stat)
    call theme_select("fluent", ok)
    call frame()
    call rest_on("open")
    at = tip_at("Open a file")
    ok = ui_node_rect("open", x, y, w, h)
    call check(at(1) >= 0.0 .and. at(2) >= y + h, "a tooltip shows below its control")
    call hold()
    call check(all(tip_at("Open a file") < 0.0), "a press puts it away")
    call rest_on("low")
    at = tip_at("At the lower edge")
    ok = ui_node_rect("low", x, y, w, h)
    call check(at(1) >= 0.0 .and. at(2) < y .and. at(2) >= 0.0, "above a control at the lower edge")
    call rest_on("same")
    call check(all(tip_at("Same") < 0.0), "none that repeats the label")
    dialog = .true.
    call frame()
    call rest_on("open")
    call check(all(tip_at("Open a file") < 0.0), "none behind a dialog")
    dialog = .false.
    call bar()
    call spoken()
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "tips: all checks passed"

contains

    subroutine frame()
        call ui_frame_begin()
        call column_begin(8.0)
        if (button("open", "", icon="document-open", tooltip="Open a file")) continue
        if (button("same", "Same", tooltip="Same")) continue
        call progress_bar(0.25, width=200.0, label="Pages fetched")
        if (slider("level", 0, 9, level, label="Loudness")) continue
        if (dropdown("choice", names, choice, label="Order")) continue
        if (list_box("list", names, choice, height=60.0, label="Results")) continue
        call column_end()
        call column_begin()
        if (button("low", "", icon="document-save", tooltip="At the lower edge")) continue
        call column_end()
        if (dialog) then
            call modal_begin("ask", "Title", width=200.0)
            call modal_end()
        end if
        call ui_present()
    end subroutine frame

    subroutine rest_on(id)
        !! The pointer comes to the control and stays for a second.
        character(*), intent(in) :: id
        type(fortui_context_t), pointer :: ctx
        ok = ui_node_rect(id, x, y, w, h)
        call check(ok, id // " is there")
        call ui_inject_pointer(399.0, 0.0, .false.)
        call frame()
        call ui_inject_pointer(x + 0.5 * w, y + 0.5 * h, .false.)
        call frame()
        ctx => get_default_context()
        call check(ctx%previous_frame%tip == 0, "nothing shows at once")
        ctx%tip_since = ctx%tip_since - 1d0
        call frame()
    end subroutine rest_on

    subroutine hold()
        call ui_inject_pointer(x + 0.5 * w, y + 0.5 * h, .true.)
        call frame()
        call ui_inject_pointer(x + 0.5 * w, y + 0.5 * h, .false.)
        call frame()
    end subroutine hold

    function tip_at(text) result(at)
        !! Where the text is painted within the window, else -1.
        character(*), intent(in) :: text
        type(fortui_context_t), pointer :: ctx
        type(paint_list_t) :: list
        integer :: i
        real :: at(2)
        ctx => get_default_context()
        call paint_frame(ctx%previous_frame, 1.0, 400.0, 300.0, list)
        at = -1.0
        do i = 1, list%n
            if (list%cmds(i)%kind /= PAINT_TEXT) cycle
            if (list%text_of(i) == text .and. text /= "Same") at = [list%cmds(i)%x, list%cmds(i)%y]
        end do
        if (text == "Same" .and. ctx%previous_frame%tip > 0) at = 0.0
    end function tip_at

    subroutine bar()
        type(fortui_context_t), pointer :: ctx
        type(paint_list_t) :: list
        integer :: i
        ctx => get_default_context()
        call frame()
        call paint_frame(ctx%previous_frame, 1.0, 400.0, 300.0, list)
        call check(any([(list%cmds(i)%kind == PAINT_RECT .and. list%cmds(i)%fill == theme%primary .and. &
            abs(list%cmds(i)%w - 50.0) < 0.5, i=1, list%n)]), "a quarter of the progress bar is filled")
    end subroutine bar

    subroutine spoken()
        character(len=:), allocatable :: page
        page = ui_frame_html()
        call check(index(page, 'aria-label="Loudness"') > 0, "a slider has its name")
        call check(index(page, 'aria-label="Order"') > 0, "a drop-down field has its name")
        call check(index(page, 'aria-label="Results"') > 0, "a list has its name")
        call check(index(page, 'Files and folders') == 0, "and no other")
        call check(index(page, '<progress max="1" value="0.25') > 0, "a progress bar says how far")
        call check(index(page, 'aria-label="Pages fetched"') > 0, "and of what")
    end subroutine spoken

    subroutine check(good, what)
        logical, intent(in) :: good
        character(*), intent(in) :: what
        if (good) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check

end program test_tips
