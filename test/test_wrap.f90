program test_wrap
    !! Text that goes on in further lines: within its width, complete, and with
    !! what follows below it.
    use fortui
    use fortui_backend_headless, only: headless_backend_t
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_paint, only: paint_list_t, paint_frame, face_weight, PAINT_TEXT
    use fortui_testing, only: ui_node_rect
    use fortui_text, only: text_width
    use fortui_theme, only: theme_select
    implicit none
    character(*), parameter :: words = "The crawler reads public pages and keeps to the rules of each site."
    integer :: stat, failures = 0
    logical :: ok
    call ui_init(headless_backend_t(), 200, 300, "wrap", stat=stat)
    call theme_select("fluent", ok)
    call lines(UI_BODY)
    call lines(UI_HEADING)
    call ui_shutdown()
    if (failures > 0) error stop 1
    print '(a)', "wrap: all checks passed"

contains

    subroutine lines(style)
        integer, intent(in) :: style
        type(fortui_context_t), pointer :: ctx
        type(paint_list_t) :: list
        character(len=:), allocatable :: read
        real :: x, y, w, h, below, last
        integer :: i, count
        call ui_frame_begin()
        call column_begin(0.0)
        call text(words, style=style, id="words", wrap=.true.)
        call text("below", id="below")
        call column_end()
        call ui_present()
        ok = ui_node_rect("words", x, y, w, h)
        ok = ui_node_rect("below", x, below, w, last)
        ctx => get_default_context()
        call paint_frame(ctx%previous_frame, 1.0, 200.0, 300.0, list)
        read = ""
        count = 0
        last = -1.0
        do i = 1, list%n
            if (list%cmds(i)%kind /= PAINT_TEXT .or. list%text_of(i) == "below") cycle
            associate (c => list%cmds(i))
                call check(c%x + text_width(list%text_of(i), c%size, face_weight(c%face)) <= 200.5, &
                    "a line stays in the window: " // list%text_of(i))
                call check(c%y > last, "each line lies below the one before")
                last = c%y
                read = read // list%text_of(i) // " "
                count = count + 1
            end associate
        end do
        call check(count > 2, "the text has several lines")
        call check(squeezed(read) == squeezed(words), "all words are there: " // read)
        call check(below >= last + 15.0 .and. abs(below - y - h) < 0.5, "what follows stands below the text")
    end subroutine lines

    function squeezed(s) result(t)
        character(*), intent(in) :: s
        character(len=:), allocatable :: t
        integer :: k
        t = ""
        do k = 1, len(s)
            if (s(k:k) /= " ") t = t // s(k:k)
        end do
    end function squeezed

    subroutine check(good, what)
        logical, intent(in) :: good
        character(*), intent(in) :: what
        if (good) return
        failures = failures + 1
        print '(a)', "FAIL: " // what
    end subroutine check
end program test_wrap
