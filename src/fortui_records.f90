module fortui_records
    !! A frame as text records for hosts that realize it with their own
    !! controls (the browser, AppKit): one record per container ('B', see
    !! box_record) and per node (node_record), fields separated by US,
    !! records by RS.
    use fortui_frame, only: ui_node_t, ui_frame_t
    use fortui_layout, only: layout_box_t, KIND_ROW, KIND_COLUMN
    use fortui_text, only: ui_str
    use fortui_icons, only: icon_svg, icon_path
    implicit none
    private

    public :: frame_records, append, node_record, box_record, clean, RS, US
    character(len=1), parameter :: RS = achar(30), US = achar(31)

contains

    subroutine frame_records(frame, buf, used)
        !! The containers, then the nodes of `frame` into buf(1:used); buf
        !! grows by doubling, so thousands of lines stay linear.
        type(ui_frame_t), intent(in) :: frame
        character(len=:), allocatable, intent(inout) :: buf
        integer, intent(out) :: used
        integer :: i
        if (.not. allocated(buf)) allocate (character(len=65536) :: buf)
        used = 0
        do i = 1, frame%box_count
            call append(buf, used, box_record(frame%boxes(i))//RS)
        end do
        do i = 1, frame%count
            call append(buf, used, node_record(frame%nodes(i))//RS)
        end do
    end subroutine frame_records

    subroutine append(buf, used, rec)
        !! rec after buf(1:used), growing buf by doubling.
        character(len=:), allocatable, intent(inout) :: buf
        integer, intent(inout) :: used
        character(*), intent(in) :: rec
        character(len=:), allocatable :: grown
        if (used + len(rec) > len(buf)) then
            allocate (character(len=max(2 * len(buf), used + len(rec))) :: grown)
            grown(1:used) = buf(1:used)
            call move_alloc(grown, buf)
        end if
        buf(used + 1:used + len(rec)) = rec
        used = used + len(rec)
    end subroutine append

    function box_record(b) result(r)
        !! Kind, parent, the box it follows, gap, cross alignment, width, id,
        !! look, anchor, wrap, viewport, padding before and after, flags (1
        !! stick, 2 reports scrolling), accessible label, x and y.
        type(layout_box_t), intent(in) :: b
        character(len=:), allocatable :: r
        real :: at(4)
        ! Hosts place rows and columns themselves: the record changes only with
        ! what they need.
        at = 0.0
        if (b%kind /= KIND_ROW .and. b%kind /= KIND_COLUMN) at = b%bounds
        r = 'B'//US//ui_str(b%kind)//US//ui_str(b%parent)//US//ui_str(b%after)// &
            US//ui_str(nint(b%gap))//US//ui_str(nint(b%cross))//US// &
            ui_str(nint(b%width))//US//clean(trim(b%id))//US//clean(trim(b%look))// &
            US//clean(trim(b%anchor))//US//trim(merge('1', '0', b%wrap))//US// &
            ui_str(nint(b%viewport))//US//ui_str(nint(b%pad_before))//US// &
            ui_str(nint(b%pad_after))//US//ui_str(merge(1, 0, b%stick) + &
            merge(2, 0, b%reports))//US//label_of(b)//US// &
            ui_str(at(1), 1)//US//ui_str(at(2), 1)//US// &
            ui_str(at(3), 1)//US//ui_str(at(4), 1)
    end function box_record

    function node_record(n) result(r)
        !! Kind, id, x, y, width, height (logical units), flags (1 focusable,
        !! 2 disabled, 8 focused, 32 checked, 64 ellipsis, 256 reveal, 512 toggle,
        !! 1024 a canvas that takes the keyboard, 2048 a text with links, 4096 a
        !! secret field), value, min,
        !! max, style, text size, box, width mode, tone, text, body, runs, look,
        !! anchor, button emphasis, file types, tooltip, symbol (SVG path data),
        !! fill colour (people's avatars), symbol name, name for assistive technology.
        type(ui_node_t), intent(in) :: n
        character(len=:), allocatable :: r
        integer :: flags

        flags = 0
        if (n%focusable) flags = ior(flags, 1)
        if (n%disabled) flags = ior(flags, 2)
        if (n%focused) flags = ior(flags, 8)
        if (n%checked) flags = ior(flags, 32)
        if (n%ellipsis) flags = ior(flags, 64)
        if (n%markdown) flags = ior(flags, 128)
        if (n%reveal) flags = ior(flags, 256)
        if (n%toggle) flags = ior(flags, 512)
        if (n%keyboard) flags = ior(flags, 1024)
        if (n%pickable) flags = ior(flags, 2048)
        if (n%secret) flags = ior(flags, 4096)
        r = ui_str(n%kind)//US//clean(trim(n%id))//US// &
            ui_str(nint(n%x))//US//ui_str(nint(n%y))//US//ui_str(nint(n%width))//US// &
            ui_str(nint(n%height))//US//ui_str(flags)//US//ui_str(n%value, 4)//US// &
            ui_str(n%min_value, 4)//US//ui_str(n%max_value, 4)//US//ui_str(n%style)//US// &
            ui_str(nint(n%text_size))//US//ui_str(n%box)//US//ui_str(n%width_mode)//US// &
            ui_str(n%tone)//US//clean(trim(n%text))//US
        if (allocated(n%body)) r = r//clean(n%body)
        r = r//US//runs(n)//US//clean(trim(n%look))//US//clean(trim(n%anchor))//US// &
            ui_str(n%emphasis) // US
        if (allocated(n%file_accept)) r = r // "1" // clean(n%file_accept)
        r = r//US
        if (allocated(n%tooltip)) r = r//clean(n%tooltip)
        r = r//US
        if (allocated(n%icon)) r = r//icon_svg(icon_path(n%icon))
        r = r//US//ui_str(n%fill)//US
        if (allocated(n%icon)) r = r//n%icon
        r = r//US
        if (allocated(n%name)) r = r//clean(n%name)
    end function node_record

    function label_of(b) result(s)
        type(layout_box_t), intent(in) :: b
        character(len=:), allocatable :: s
        s = ''
        if (allocated(b%label)) s = clean(b%label)
    end function label_of

    function runs(n) result(s)
        !! "end:tone,end:tone" of rich text, or empty.
        type(ui_node_t), intent(in) :: n
        character(len=:), allocatable :: s
        integer :: k

        s = ''
        if (.not. allocated(n%run_end)) return
        do k = 1, size(n%run_end)
            if (k > 1) s = s//','
            s = s//ui_str(n%run_end(k))//':'//ui_str(n%run_tone(k))
        end do
    end function runs

    function clean(s) result(r)
        !! Separators cannot occur inside a field.
        character(len=*), intent(in) :: s
        character(len=len(s)) :: r
        integer :: i

        r = s
        do i = 1, len(r)
            if (r(i:i) == RS .or. r(i:i) == US) r(i:i) = " "
        end do
    end function clean

end module fortui_records
