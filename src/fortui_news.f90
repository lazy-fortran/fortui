module fortui_news
    !! Frames that need no composition: keys that only go on to somewhere
    !! else, and pictures that replace the last ones. A desktop or a player
    !! handles them between ui_frame_begin and ui_keep_frame, and composes
    !! everything else as usual.
    use iso_fortran_env, only: int32
    use fortui_canvas, only: canvas_to_world, LAYER_IMAGE
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_input, only: key_press_t, input_state_t, hit_test
    implicit none
    private
    public :: ui_news, ui_keys_done, canvas_image_news

    type, public :: ui_news_t
        !! What has arrived for one canvas.
        logical :: is_small = .false.             ! and for nothing else, and nothing but this
        type(key_press_t), allocatable :: keys(:)
        logical :: has_moved = .false.            ! the pointer, over the canvas as before
        real :: x = 0.0, y = 0.0                  ! in its coordinates
        integer :: mods = 0
    end type ui_news_t

contains

    function ui_news(canvas) result(news)
        !! Call it after ui_frame_begin. The canvas, begun with `keyboard`,
        !! belongs to the last frame.
        character(*), intent(in) :: canvas
        type(ui_news_t) :: news
        type(fortui_context_t), pointer :: ctx
        integer :: n
        allocate (news%keys(0))
        ctx => get_default_context()
        if (.not. associated(ctx)) return
        if (.not. ctx%in_frame .or. ctx%must_compose .or. ctx%followup) return
        n = ctx%previous_frame%find(canvas)
        if (n == 0 .or. .not. is_quiet(ctx%input)) return
        associate (node => ctx%previous_frame%nodes(n), input => ctx%input)
            if (input%press_shown > 0) then
                if (.not. (node%keyboard .and. node%focused .and. trim(input%focus_id) == trim(node%id))) return
                if (any(input%presses(:input%press_shown)%wanted)) return
                news%keys = input%presses(:input%press_shown)
            end if
            news%mods = input%mods_down
            news%has_moved = input%pointer_dx /= 0.0 .or. input%pointer_dy /= 0.0
            if (news%has_moved) then
                if (.not. node%hovered .or. input%pointer_down) return
                if (hit_test(ctx%previous_frame, input%pointer_x, input%pointer_y, .false.) /= n) return
                call canvas_to_world(node%canvas_view, input%pointer_x - node%x, input%pointer_y - node%y, &
                    news%x, news%y)
            end if
        end associate
        news%is_small = .true.
    end function ui_news

    subroutine ui_keys_done()
        !! The keys of `ui_news` have been handled, so a composition of this
        !! frame does not get them again.
        type(fortui_context_t), pointer :: ctx
        integer :: k, shown
        ctx => get_default_context()
        if (.not. associated(ctx)) return
        associate (input => ctx%input)
            shown = input%press_shown
            do k = shown + 1, input%press_count
                input%presses(k - shown) = input%presses(k)
            end do
            input%press_count = input%press_count - shown
            input%press_shown = 0
            input%text_len = 0
        end associate
    end subroutine ui_keys_done

    pure logical function is_quiet(input)
        !! Apart from keys and movements of the pointer.
        type(input_state_t), intent(in) :: input
        is_quiet = .not. (input%resized .or. input%pointer_pressed .or. input%pointer_released .or. &
            input%middle_pressed .or. input%middle_released .or. input%secondary_pressed .or. &
            input%wheel /= 0.0 .or. input%wheel_x /= 0.0 .or. input%scroll_y /= 0 .or. &
            input%pinch /= 1.0 .or. input%gesture .or. input%touch_count > 0 .or. &
            input%host_count > 0 .or. input%menu_tag /= 0 .or. input%dropped /= 0 .or. &
            input%drag_over /= 0 .or. input%load_kind /= 0 .or. &
            (input%text_len > 0 .and. input%press_shown == 0))
    end function is_quiet

    subroutine canvas_image_news(canvas, key, generation, rgba, areas, ok)
        !! The picture that canvas_image_lent showed in the last frame is now
        !! this one, of the same size and at the same place. The caller keeps
        !! it as it is until the next one.
        character(*), intent(in) :: canvas, key
        integer, intent(in) :: generation, areas(:, :)
        integer(int32), intent(in), contiguous, target :: rgba(:, :)
        logical, intent(out) :: ok
        type(fortui_context_t), pointer :: ctx
        integer :: slot
        ok = .false.
        ctx => get_default_context()
        if (.not. associated(ctx)) return
        slot = ctx%canvas%lookup(canvas // "/" // key)
        if (slot == 0) return
        associate (l => ctx%canvas%layers(slot))
            if (l%kind /= LAYER_IMAGE .or. .not. associated(l%lent)) return
            if (l%image_width /= size(rgba, 1) .or. l%image_height /= size(rgba, 2)) return
        end associate
        call ctx%canvas%renew_lent(slot, generation, rgba, areas, ctx%canvas%layers(slot)%is_opaque)
        ctx%has_news = .true.
        ok = .true.
    end subroutine canvas_image_news
end module fortui_news
