program test_kept_cells
    !! A grid that keeps the rows that did not change shows the same pixels as
    !! the one beside it, which moves by a pixel in each frame and so is made
    !! anew. From frame to frame a few cells change, or the font.
    use, intrinsic :: iso_fortran_env, only: int8, int32
    use fortui
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_gui, only: gui_backend_t, gui_read_pixels
    implicit none
    integer, parameter :: COLS = 24, ROWS = 7, CW = 9, CH = 18, EDGE = 20, FRAMES = 500
    integer, parameter :: LEFT = 16, TOP = 16 ! of the canvas in the window
    integer, parameter :: FLAGS(7) = [0, CELL_BOLD, CELL_ITALIC, CELL_UNDERLINE, CELL_STRIKE, CELL_BOLD, 0]
    integer(int32) :: cp(COLS * ROWS), fg(COLS * ROWS), bg(COLS * ROWS), attr(COLS * ROWS), tone
    integer(int8), allocatable :: px(:, :, :)
    type(gui_backend_t) :: b
    type(fortui_context_t), pointer :: ctx
    type(canvas_view_t) :: view
    real :: r(6), size_px
    integer :: n, j, k, first, last, w, h, stat, state(64), wrong, moved

    state = 4711
    call random_seed(put=state)
    b%offscreen = .true.
    call ui_init(b, 560, 200, "kept", theme_name="fluent-light", stat=stat)
    if (stat /= 0) stop
    ctx => get_default_context()
    cp = 32
    fg = ui_rgba(0, 0, 0)
    bg = ui_rgba(255, 255, 255)
    attr = 0
    wrong = 0
    size_px = 14.0
    do n = 1, FRAMES
        call random_number(r)
        first = 1 + int(r(1) * COLS * ROWS)
        last = min(COLS * ROWS, first + int(12.0 * r(2)))
        tone = ui_rgba(int(200 * r(3)), int(200 * r(4)), 90)
        select case (int(r(5) * 8))
        case (0:2)
            cp(first:last) = [(33 + mod(k * 7 + n, 94), k=first, last)]
        case (3)
            cp(first:last) = merge(32, int(z'253C'), r(6) > 0.5)
        case (4)
            fg(first:last) = tone
        case (5)
            bg(first:last) = ior(tone, int(z'606060', int32))
        case (6)
            attr(first:last) = FLAGS(1 + int(r(6) * 7.0))
        case (7)
            if (r(6) > 0.8) size_px = 11.0 + int(5.0 * r(1))
        end select
        moved = mod(n, 2)
        if (n == FRAMES) then ! backgrounds alone, rows that begin and end with the same one among them
            cp = 32
            attr = 0
            bg = [(ui_rgba(10 * mod(k, COLS - 1), 100, 200), k=1, COLS * ROWS)]
        end if
        call ui_frame_begin()
        call canvas_begin("c", view, width=520.0, height=160.0, fill=ui_rgba(255, 255, 255))
        call canvas_cells("kept", n, COLS, ROWS, cp, fg, bg, attr, real(EDGE), real(EDGE), real(COLS * CW), &
            real(ROWS * CH), size_px)
        call canvas_cells("anew", n, COLS, ROWS, cp, fg, bg, attr, real(2 * EDGE + COLS * CW + moved), &
            real(EDGE), real(COLS * CW), real(ROWS * CH), size_px)
        call canvas_end(view)
        call ui_present()
        call gui_read_pixels(ctx%backend, px, w, h)
        j = EDGE + COLS * CW + moved
        if (count(px(1, :, :) /= px(1, 1, 1)) < 300) error stop "nothing is shown"
        if (any(px(:, LEFT + EDGE + 1:LEFT + EDGE + COLS * CW, TOP + EDGE + 1:TOP + EDGE + ROWS * CH) /= &
            px(:, LEFT + EDGE + j + 1:LEFT + EDGE + j + COLS * CW, TOP + EDGE + 1:TOP + EDGE + ROWS * CH))) &
            wrong = wrong + 1
    end do
    do k = 1, COLS * ROWS
        j = LEFT + EDGE + mod(k - 1, COLS) * CW + CW / 2
        if (any(iand(int(px(:3, j, TOP + EDGE + (k - 1) / COLS * CH + CH / 2)), 255) /= [10 * mod(k, COLS - 1), 100, 200])) &
            error stop "a cell has the background of another"
    end do
    call ui_shutdown()
    if (wrong > 0) then
        print '(i0, a)', wrong, " frames differ from cells made anew"
        error stop 1
    end if
    print '(i0, a)', FRAMES, " frames as if made anew"
end program test_kept_cells
