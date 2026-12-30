module fortui_html
    !! A composed frame as HTML, as the browser backend's host would build it:
    !! the same elements, classes, styles and data-keys. A server composes the
    !! first frame of a page (with the headless backend) and sends this HTML, so
    !! the page shows before any script runs; the browser backend then adopts the
    !! elements by key instead of rebuilding them.
    use fortui_frame, only: ui_frame_t, ui_node_t, UI_TEXT, UI_BUTTON, UI_LINK, UI_SLIDER, UI_MENU_ITEM, UI_SEPARATOR, UI_PROGRESS, &
        UI_CHECKBOX, UI_TAB, UI_CANVAS, UI_SCROLL_TEXT, UI_TEXT_INPUT, UI_TEXT_AREA, UI_LIST_BOX, &
        UI_CHIP, UI_ICON, UI_SELECT, &
        WIDTH_FIXED, &
        WIDTH_FILL
    use fortui_layout, only: KIND_ROW, KIND_SPLIT, KIND_PANE, KIND_DIALOG, KIND_SCROLL, KIND_POPUP, &
        KIND_TOASTS, KIND_OVERLAY
    use fortui_icons, only: icon_svg, icon_path
    use fortui_text, only: ui_str
    use fortui_context, only: fortui_context_t, get_default_context
    implicit none
    private

    public :: frame_to_html, html_escape, ui_frame_html

contains

    function frame_to_html(frame) result(html)
        !! The root container with everything in it.
        type(ui_frame_t), intent(in) :: frame
        character(len=:), allocatable :: html
        character(len=:), allocatable :: keys(:), buf
        integer, allocatable :: anon(:), node_first(:), node_next(:), box_first(:), box_next(:)
        integer :: i, p, used

        ! Keys as the host makes them: kind:id, or kind:~n for the n-th node
        ! without id of that kind.
        allocate (character(len=128) :: keys(frame%count))
        allocate (anon(0:max(0, maxval(frame%nodes(:frame%count)%kind))))
        anon = 0
        do i = 1, frame%count
            associate (n => frame%nodes(i))
                if (len_trim(n%id) == 0) then
                    anon(n%kind) = anon(n%kind) + 1
                    keys(i) = ui_str(n%kind)//':~'//ui_str(anon(n%kind))
                else
                    keys(i) = ui_str(n%kind)//':'//trim(n%id)
                end if
            end associate
        end do
        ! Nodes and boxes of each container in composition order, as linked lists.
        allocate (node_first(0:frame%box_count), node_next(frame%count))
        allocate (box_first(0:frame%box_count), box_next(frame%box_count))
        node_first = 0
        box_first = 0
        do i = frame%count, 1, -1
            p = frame%nodes(i)%box
            node_next(i) = node_first(p)
            node_first(p) = i
        end do
        do i = frame%box_count, 1, -1
            p = frame%boxes(i)%parent
            box_next(i) = box_first(p)
            box_first(p) = i
        end do
        ! The page grows in one buffer that doubles, so its length costs linear time.
        allocate (character(len=4096) :: buf)
        used = 0
        call put('<div class="fui-root fui-box fui-col">')
        call children(0)
        call put('</div>')
        html = buf(1:used)

    contains

        subroutine put(s)
            character(len=*), intent(in) :: s
            character(len=:), allocatable :: grown
            if (used + len(s) > len(buf)) then
                allocate (character(len=max(2 * len(buf), used + len(s))) :: grown)
                grown(1:used) = buf(1:used)
                call move_alloc(grown, buf)
            end if
            buf(used + 1:used + len(s)) = s
            used = used + len(s)
        end subroutine put

        recursive subroutine children(parent)
            !! Boxes and nodes of `parent` in composition order: a box opened after
            !! node c comes between node c and node c + 1.
            integer, intent(in) :: parent
            integer :: b, k

            b = box_first(parent)
            k = node_first(parent)
            do while (b > 0 .or. k > 0)
                if (b > 0 .and. k > 0) then
                    if (frame%boxes(b)%after < k) then
                        call box_html(b)
                        b = box_next(b)
                    else
                        call put(node_html(k, in_row(parent)))
                        k = node_next(k)
                    end if
                else if (b > 0) then
                    call box_html(b)
                    b = box_next(b)
                else
                    call put(node_html(k, in_row(parent)))
                    k = node_next(k)
                end if
            end do
        end subroutine children

        recursive subroutine box_html(b)
            integer, intent(in) :: b
            character(len=:), allocatable :: s, style, cls

            associate (x => frame%boxes(b))
                cls = 'fui-box fui-col'
                if (x%kind == KIND_ROW .or. x%kind == KIND_SPLIT) cls = 'fui-box fui-row'
                if (x%cross > 0.0) cls = cls//' fui-centred'
                if (x%wrap) cls = cls//' fui-wrap'
                style = 'gap: '//ui_str(nint(x%gap))//'px;'
                if (x%cross > 0.0) style = style//' min-height: '//ui_str(nint(x%cross))//'px;'
                if (x%kind == KIND_PANE .and. x%width >= 0.0) style = style//' width: '// &
                    ui_str(nint(x%width))//'px; flex: 0 0 auto;'
                select case (x%kind)
                case (KIND_SCROLL)
                    cls = cls//' fui-scroll'
                    style = style//' height: '//ui_str(nint(x%viewport))//'px; --fui-before: '// &
                        ui_str(nint(x%pad_before))//'px; --fui-after: '//ui_str(nint(x%pad_after))//'px;'
                case (KIND_POPUP)
                    cls = cls//' fui-popup'
                case (KIND_TOASTS)
                    cls = cls//' fui-toasts'
                case (KIND_OVERLAY)
                    cls = cls//' fui-overlay'
                end select
            end associate
            s = '<div data-key="b'//ui_str(b)//'" class="'//cls//'"'
            if (len_trim(frame%boxes(b)%id) > 0) s = s//' data-box="'// &
                html_escape(trim(frame%boxes(b)%id))//'"'
            if (frame%boxes(b)%kind == KIND_DIALOG) then
                if (allocated(frame%boxes(b)%label)) then
                    s = s//' role="dialog" aria-modal="true" aria-label="'// &
                        html_escape(frame%boxes(b)%label)//'"'
                else
                    s = s//' role="dialog" aria-modal="true" aria-label="Open file"'
                end if
            end if
            s = s//marks(frame%boxes(b)%look, frame%boxes(b)%anchor)
            call put(s//' style="'//style//'">')
            call children(b)
            call put('</div>')
        end subroutine box_html

        logical function in_row(b)
            integer, intent(in) :: b
            in_row = .false.
            if (b > 0) in_row = frame%boxes(b)%kind == KIND_ROW .or. &
                frame%boxes(b)%kind == KIND_SPLIT
        end function in_row

        function symbol(n) result(svg)
            !! The node's symbol as inline SVG, or nothing.
            type(ui_node_t), intent(in) :: n
            character(len=:), allocatable :: svg
            svg = ''
            if (.not. allocated(n%icon)) return
            svg = '<svg viewBox="0 0 24 24" aria-hidden="true" class="fui-icon"><path d="'// &
                icon_svg(icon_path(n%icon))//'"></path></svg>'
        end function symbol

        function labelled(text) result(s)
            character(*), intent(in) :: text
            character(len=:), allocatable :: s
            s = text
            if (len(text) > 0) s = '<span>'//text//'</span>'
        end function labelled

        function node_html(k, row) result(s)
            integer, intent(in) :: k
            logical, intent(in) :: row
            integer :: j
            character(len=:), allocatable :: s, a, style, text, body

            associate (n => frame%nodes(k))
                text = html_escape(trim(n%text))
                body = ''
                if (allocated(n%body)) body = html_escape(n%body)
                a = ' class="fui fui-k'//ui_str(n%kind)
                if ((n%kind == UI_TEXT .or. n%kind == UI_LINK) .and. n%ellipsis) a = a//' fui-ellipsis'
                a = a//'" data-key="'//html_escape(trim(keys(k)))//'"'
                if (len_trim(n%id) > 0) a = a//' data-id="'//html_escape(trim(n%id))//'"'
                a = a//' data-style="'//ui_str(n%style)//'" data-tone="'//ui_str(n%tone)//'"'
                if (n%emphasis /= 0) a = a//' data-emphasis="'//ui_str(n%emphasis)//'"'
                a = a//marks(n%look, n%anchor)
                if (allocated(n%name)) a = a//' aria-label="'//html_escape(n%name)//'"'
                if (n%disabled) a = a//' disabled'
                ! The control with the focus (ui_focus) has it when the page loads.
                if (n%focused .and. n%kind /= UI_CHECKBOX .and. n%kind /= UI_SCROLL_TEXT) &
                    a = a//' autofocus'
                style = 'font-size: '//ui_str(nint(n%text_size))//'px;'//width_style(n, row)
                select case (n%kind)
                case (UI_BUTTON, UI_TAB, UI_CANVAS, UI_SCROLL_TEXT)
                    style = style//' height: '//ui_str(nint(n%height))//'px;'
                end select
                a = a//' style="'//style//'"'
                select case (n%kind)
                case (UI_BUTTON)
                    if (n%toggle) a = ' aria-pressed="'//trim(merge('true ', 'false', n%checked))// &
                        '"'//a
                    if (allocated(n%tooltip)) a = ' title="'//html_escape(n%tooltip)// &
                        '" aria-label="'//html_escape(n%tooltip)//'"'//a
                    s = '<button type="button"'//a//'>'//symbol(n)//labelled(text)//'</button>'
                case (UI_MENU_ITEM)
                    if (n%look == 'fui-menubar') then
                        a = ' aria-haspopup="menu" aria-expanded="'// &
                            trim(merge('true ', 'false', n%checked))//'"'//a
                    else if (n%toggle) then
                        a = ' role="menuitemcheckbox" aria-checked="'// &
                            trim(merge('true ', 'false', n%checked))//'"'//a
                    else
                        a = ' role="menuitem"'//a
                    end if
                    s = '<button type="button"'//a//'>'//symbol(n)//'<span>'//text//'</span>'
                    if (len(body) > 0) s = s//'<kbd>'//body//'</kbd>'
                    s = s//'</button>'
                case (UI_SEPARATOR)
                    s = '<hr role="separator">'
                case (UI_CHIP)
                    if (n%focusable) then
                        s = '<button type="button" aria-pressed="'// &
                            trim(merge('true ', 'false', n%checked))//'"'//a//'>'//symbol(n)// &
                            labelled(text)//'</button>'
                    else
                        s = '<span'//a//'>'//text//'</span>'
                    end if
                case (UI_ICON)
                    s = '<span'//a//'>'//symbol(n)//'</span>'
                case (UI_SELECT)
                    s = '<select'//a//'>'
                    block
                        integer :: at, e
                        at = 1
                        j = 0
                        do while (at <= len(body))
                            e = index(body(at:), achar(10))
                            if (e == 0) exit
                            j = j + 1
                            s = s//'<option value="'//ui_str(j)//'"'
                            if (j == nint(n%value)) s = s//' selected'
                            s = s//'>'//body(at:at + e - 2)//'</option>'
                            at = at + e
                        end do
                    end block
                    s = s//'</select>'
                case (UI_LINK)
                    s = '<a href="'//body//'"'//a//'>'//text//'</a>'
                case (UI_TAB)
                    if (n%checked) then
                        s = '<button type="button" role="tab" aria-selected="true"'
                    else
                        s = '<button type="button" role="tab" aria-selected="false"'
                    end if
                    s = s//a//'>'//text//'</button>'
                case (UI_PROGRESS)
                    s = '<progress max="1" value="'//ui_str(n%value, 4)//'"'//a//'></progress>'
                case (UI_SLIDER)
                    s = '<input type="range" step="any" min="'//ui_str(n%min_value, 4)// &
                        '" max="'//ui_str(n%max_value, 4)//'" value="'//ui_str(n%value, 4)// &
                        '"'//a//'>'
                case (UI_CHECKBOX)
                    s = '<label'//a//'><input type="checkbox"'
                    if (n%checked) s = s//' checked'
                    if (n%focused) s = s//' autofocus'
                    s = s//'><span>'//text//'</span></label>'
                case (UI_CANVAS)
                    s = '<canvas width="'//ui_str(nint(n%width))//'" height="'// &
                        ui_str(nint(n%height))//'"'//a//'></canvas>'
                case (UI_LIST_BOX)
                    s = '<select size="12"'//a//'>'
                    do j = 1, n%line_count
                        s = s//'<option value="'//ui_str(j)//'"'
                        if (j == nint(n%value)) s = s//' selected'
                        s = s//'>'//html_escape(n%body(n%lines(j)%first:n%lines(j)%last))// &
                            '</option>'
                    end do
                    s = s//'</select>'
                case (UI_SCROLL_TEXT)
                    s = '<div'//a//'>'//body//'</div>'
                case (UI_TEXT_INPUT)
                    if (n%secret) then ! never into the page
                        s = '<input type="password" autocomplete="off" placeholder="'//text//'"'//a//'>'
                    else
                        s = '<input type="text" value="'//body//'" placeholder="'//text//'"'//a//'>'
                    end if
                case (UI_TEXT_AREA)
                    s = '<textarea rows="'//ui_str(n%line_count)//'" placeholder="'//text//'"'// &
                        a//'>'//body//'</textarea>'
                case default
                    if (allocated(n%run_end)) text = runs_html(trim(n%text), n%run_end, n%run_tone)
                    s = '<div'//a//'>'//text//'</div>'
                end select
            end associate
        end function node_html

    end function frame_to_html

    function ui_frame_html() result(html)
        !! The last presented frame of the running application as HTML.
        character(len=:), allocatable :: html
        type(fortui_context_t), pointer :: ctx

        html = ''
        ctx => get_default_context()
        if (.not. associated(ctx)) return
        html = frame_to_html(ctx%previous_frame)
    end function ui_frame_html

    function runs_html(text, ends, tones) result(s)
        !! Rich text as spans, as the browser host builds it.
        character(len=*), intent(in) :: text
        integer, intent(in) :: ends(:), tones(:)
        character(len=:), allocatable :: s
        integer :: k, at, e

        s = ''
        at = 0
        do k = 1, size(ends)
            e = min(ends(k), len(text))
            if (e <= at) cycle
            if (tones(k) /= 0) then
                s = s//'<span data-t="'//ui_str(tones(k))//'">'//html_escape(text(at + 1:e))//'</span>'
            else
                s = s//'<span>'//html_escape(text(at + 1:e))//'</span>'
            end if
            at = e
        end do
        if (at < len(text)) s = s//html_escape(text(at + 1:))
    end function runs_html

    function marks(look, anchor) result(s)
        !! The style name as data-look and the page address as id, where given.
        character(len=*), intent(in) :: look, anchor
        character(len=:), allocatable :: s

        s = ''
        if (len_trim(look) > 0) s = s//' data-look="'//html_escape(trim(look))//'"'
        if (len_trim(anchor) > 0) s = s//' id="'//html_escape(trim(anchor))//'"'
    end function marks

    function width_style(n, row) result(s)
        !! As the host sizes elements: fixed width, filling the container, or natural.
        type(ui_node_t), intent(in) :: n
        logical, intent(in) :: row
        character(len=:), allocatable :: s

        select case (n%width_mode)
        case (WIDTH_FIXED)
            s = ' width: '//ui_str(nint(n%width))//'px; flex: 0 0 auto;'
        case (WIDTH_FILL)
            if (row) then
                s = ' min-width: 0px; flex: 1 1 0px;'
            else
                s = ' min-width: 0px; align-self: stretch;'
            end if
        case default
            s = ' flex: 0 0 auto;'
        end select
    end function width_style

    function html_escape(s) result(r)
        !! Text for HTML content and attribute values.
        character(len=*), intent(in) :: s
        character(len=:), allocatable :: r
        integer :: i, n

        n = 0
        do i = 1, len(s)
            select case (s(i:i))
            case ('&'); n = n + 5
            case ('<', '>'); n = n + 4
            case ('"'); n = n + 6
            case default; n = n + 1
            end select
        end do
        allocate (character(len=n) :: r)
        n = 0
        do i = 1, len(s)
            select case (s(i:i))
            case ('&'); r(n + 1:n + 5) = '&amp;'; n = n + 5
            case ('<'); r(n + 1:n + 4) = '&lt;'; n = n + 4
            case ('>'); r(n + 1:n + 4) = '&gt;'; n = n + 4
            case ('"'); r(n + 1:n + 6) = '&quot;'; n = n + 6
            case default; r(n + 1:n + 1) = s(i:i); n = n + 1
            end select
        end do
    end function html_escape

end module fortui_html
