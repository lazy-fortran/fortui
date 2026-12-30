module fortui_file_dialog
    !! An owned Open request. Compose only this dialog while it is active, so
    !! keyboard and pointer input cannot reach the document underneath it.
    use iso_fortran_env, only: int8, int64
    use fortui_files
    use fortui_core, only: ui_request_frame, ui_shortcut, ui_window_size
    use fortui_widgets, only: text, button, text_input, checkbox, list_box, ui_focus
    use fortui_layout, only: column_begin, column_end, row_begin, row_end, &
        layout_available, dialog_begin, dialog_end
    use fortui_context, only: fortui_context_t, get_default_context
    use fortui_frame, only: UI_TITLE, UI_CAPTION, UI_HEADING, UI_TONE_NEGATIVE, UI_FILL, &
        UI_EMPHASIS_PRIMARY, ui_control_height
    use fortui_input, only: input_host_value
    use fortui_menus, only: tool_button
    use fortui_text, only: text_line_height, ui_str
    implicit none
    private
    public :: FILE_IDLE, FILE_PENDING, FILE_ACCEPTED, FILE_CANCELLED
    integer(int64) :: next_request = 0
    type, public :: file_dialog_t
        integer :: status = FILE_IDLE
        logical :: active = .false., hidden = .false., all_files = .false.
        ! Choosing a folder: only folders are listed and the result is one.
        logical :: directory = .false.
        logical :: first_frame = .false.
        character(:), allocatable :: title, folder, location, filename, search, message
        character(:), allocatable :: extensions, path, name
        integer(int8), allocatable :: bytes(:)
        type(file_entry_t), allocatable :: entries(:)
        integer :: selected = 0
        integer(int64) :: request = 0
    end type
    public :: file_dialog_open, file_dialog_show, file_open_button
    public :: folder_dialog_open, folder_open_button
    public :: file_dialog_poll, file_dialog_cancel
contains
    subroutine file_dialog_open(d, title, initial, extensions)
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in), optional :: title, initial, extensions
        call file_dialog_cancel(d)
        d%directory = .false.
        d%title = "Open file"
        if (present(title)) d%title = title
        call start_dialog(d, initial, extensions)
    end subroutine
    subroutine folder_dialog_open(d, title, initial)
        !! Choose a folder; on acceptance d%path is the folder.
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in), optional :: title, initial
        call file_dialog_cancel(d)
        d%directory = .true.
        d%title = "Choose folder"
        if (present(title)) d%title = title
        call start_dialog(d, initial)
    end subroutine
    subroutine start_dialog(d, initial, extensions)
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in), optional :: initial, extensions
        character(:), allocatable :: start
        type(fortui_context_t), pointer :: ctx
        d%extensions = ""
        if (present(extensions)) d%extensions = extensions
        d%filename = ""
        d%search = ""
        d%path = ""
        d%name = ""
        if (allocated(d%bytes)) deallocate(d%bytes)
        start = file_home()
        if (allocated(d%folder)) start = d%folder
        if (present(initial)) then
            if (len_trim(initial) > 0) then
                start = initial
                if (.not. file_is_directory(start)) start = file_parent(start)
            end if
        end if
        if (.not. allocated(d%folder)) d%folder = file_home()
        if (.not. file_is_directory(d%folder)) d%folder = "."
        d%folder = file_absolute(start)
        d%status = FILE_PENDING
        d%active = .false.
        ctx => get_default_context()
        if (associated(ctx)) then
            if (allocated(ctx%backend)) then
                if (next_request == huge(next_request)) next_request = 0
                next_request = next_request + 1
                if (ctx%backend%file_open(next_request, d%title, file_absolute(start), &
                    d%extensions, d%directory)) then
                    d%request = next_request
                    call ui_request_frame()
                    return
                end if
            end if
        end if
        call navigate(d, start)
        if (.not. allocated(d%entries)) call navigate(d, d%folder)
        d%active = .true.
        d%first_frame = .true.
        call ui_request_frame()
    end subroutine
    subroutine file_dialog_cancel(d)
        type(file_dialog_t), intent(inout) :: d
        type(fortui_context_t), pointer :: ctx
        if (d%request /= 0) then
            ctx => get_default_context()
            if (associated(ctx)) then
                if (allocated(ctx%backend)) call ctx%backend%file_cancel(d%request)
            end if
        end if
        d%request = 0
        d%active = .false.
        d%status = FILE_CANCELLED
    end subroutine
    subroutine file_dialog_poll(d)
        type(file_dialog_t), intent(inout) :: d
        type(fortui_context_t), pointer :: ctx
        character(:), allocatable :: path, folder
        integer :: status
        if (d%request == 0) return
        ctx => get_default_context()
        if (.not. associated(ctx)) then
            call file_dialog_cancel(d)
            return
        end if
        if (.not. allocated(ctx%backend)) then
            call file_dialog_cancel(d)
            return
        end if
        call ctx%backend%file_poll(d%request, status, path)
        if (status == FILE_PENDING) return
        d%request = 0
        select case (status)
        case (FILE_ACCEPTED)
            d%path = path
            d%name = file_name(path)
            d%folder = file_parent(path)
            if (d%directory) d%folder = path
            d%status = FILE_ACCEPTED
        case (FILE_CANCELLED)
            d%status = FILE_CANCELLED
        case default
            ! Keep file opening available when the desktop service is missing.
            folder = d%folder
            call navigate(d, folder)
            d%active = .true.
            d%first_frame = .true.
        end select
        call ui_request_frame()
    end subroutine
    subroutine file_open_button(id, label, d, title, initial, extensions, width, icon)
        !! A button that opens the file chooser (in a browser the page's);
        !! poll `d` for the result. With `icon`, a tool button of a toolbar.
        character(*), intent(in) :: id, label
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in), optional :: title, initial, extensions, icon
        real, intent(in), optional :: width
        type(fortui_context_t), pointer :: ctx
        character(:), allocatable :: picked, msg
        integer :: k, u, ios
        logical :: clicked
        call file_dialog_poll(d)
        if (present(icon)) then
            clicked = tool_button(id, label, icon)
        else
            clicked = button(id, label, width=width)
        end if
        ctx => get_default_context()
        if (.not. associated(ctx)) return
        k = ctx%current_frame%count
        if (k < 1) return
        ctx%current_frame%nodes(k)%file_accept = ""
        if (present(extensions)) ctx%current_frame%nodes(k)%file_accept = extensions
        if (ctx%backend_name == "web") then
            if (.not. input_host_value(ctx%input, &
                trim(ctx%current_frame%nodes(k)%id), picked)) return
            d%message = ""
            if (len(picked) == 0) then
                d%status = FILE_CANCELLED
                return
            end if
            ! The host owns the temporary capability until its bytes are copied.
            call file_read(picked, d%bytes, msg)
            open(newunit=u, file=picked, status="old", iostat=ios)
            if (ios == 0) close(u, status="delete")
            if (len(msg) > 0) then
                d%message = msg
                d%status = FILE_CANCELLED
                return
            end if
            d%path = ""
            d%name = file_name(picked)
            d%status = FILE_ACCEPTED
        else if (clicked) then
            call file_dialog_open(d, title, initial, extensions)
        end if
    end subroutine
    subroutine folder_open_button(id, label, d, title, initial, width, icon)
        !! A button that opens the folder chooser; poll `d` for the result.
        !! With `icon`, a tool button of a toolbar.
        character(*), intent(in) :: id, label
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in), optional :: title, initial, icon
        real, intent(in), optional :: width
        logical :: clicked
        call file_dialog_poll(d)
        if (present(icon)) then
            clicked = tool_button(id, label, icon)
        else
            clicked = button(id, label, width=width)
        end if
        if (clicked) call folder_dialog_open(d, title, initial)
    end subroutine
    subroutine navigate(d, folder)
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in) :: folder
        type(file_entry_t), allocatable :: entries(:)
        character(:), allocatable :: message, filter, full
        full = file_absolute(folder)
        filter = d%extensions
        if (d%all_files) filter = ""
        call file_list(full, entries, message, filter, d%hidden)
        if (d%directory) entries = pack(entries, entries%directory)
        d%message = message
        if (.not. file_is_directory(full)) return
        d%folder = full
        d%location = full
        d%filename = ""
        d%selected = 0
        call move_alloc(entries, d%entries)
    end subroutine
    subroutine accept_name(d)
        type(file_dialog_t), intent(inout) :: d
        character(:), allocatable :: path
        if (d%directory .and. len_trim(d%filename) == 0) then
            call accept_folder(d, d%folder)
            return
        end if
        if (len_trim(d%filename) == 0) return
        path = file_join(d%folder, trim(d%filename))
        if (file_is_directory(path)) then
            call navigate(d, path)
            return
        end if
        if (.not. file_is_readable(path)) then
            d%message = "Cannot open this file. Check its location and permissions."
            return
        end if
        d%path = path
        d%name = file_name(path)
        d%active = .false.
        d%status = FILE_ACCEPTED
        call ui_request_frame()
    end subroutine
    subroutine accept_folder(d, folder)
        type(file_dialog_t), intent(inout) :: d
        character(*), intent(in) :: folder
        if (.not. file_is_directory(folder)) then
            d%message = "This folder does not exist. Check its location."
            return
        end if
        d%path = file_absolute(folder)
        d%name = file_name(d%path)
        d%folder = d%path
        d%active = .false.
        d%status = FILE_ACCEPTED
        call ui_request_frame()
    end subroutine
    subroutine file_dialog_show(d)
        type(file_dialog_t), intent(inout) :: d
        character(:), allocatable :: labels(:), home, next, needle
        integer, allocatable :: map(:)
        real :: w, h, gap, list_h, side
        integer :: i, n, longest, selected, old
        logical :: changed, go, submit, compact
        call file_dialog_poll(d)
        if (.not. d%active) return
        if (ui_shortcut("Escape", label="Cancel")) then
            d%status = FILE_CANCELLED
            d%active = .false.
            call ui_request_frame()
            return
        end if
        call ui_window_size(w, h)
        compact = h < 520.0
        gap = 6.0
        if (compact) gap = 4.0
        call dialog_begin("file-dialog", 880.0, 660.0, gap, merge(8.0,16.0,compact))
        call text(d%title, style=merge(UI_HEADING,UI_TITLE,compact))
        call layout_available(w, h)
        call row_begin(gap)
        if (button("up", "Up", width=52.0) .or. &
            ui_shortcut("alt+ArrowUp", label="Up folder")) then
            next = file_parent(d%folder)
            call navigate(d, next)
        end if
        if (text_input("location", d%location, submitted=submit, &
            width=max(100.0, w - 58.0))) continue
        if (submit) then
            next = d%location
            call navigate(d, next)
        end if
        call row_end()
        if (ui_shortcut("mod+l", label="Location")) call ui_focus("location")
        if (text_input("search", d%search, placeholder="Filter this folder", &
            width=UI_FILL)) continue
        call layout_available(w, h)
        list_h = max(48.0, h - 4 * (ui_control_height() + gap) - &
            2 * text_line_height(15.0))
        if (compact) list_h = max(32.0, h - 3 * (ui_control_height() + gap) - &
            text_line_height(15.0) - gap)
        side = min(128.0, max(80.0, w * 0.2))
        call row_begin(gap)
        if (.not. compact) then
            call column_begin(gap)
            home = file_home()
            if (button("home", "Home", width=side)) call navigate(d, home)
            if (button("pictures", "Pictures", width=side)) &
                call navigate(d, file_join(home, "Pictures"))
            if (button("downloads", "Downloads", width=side)) &
                call navigate(d, file_join(home, "Downloads"))
            call column_end()
        end if
        n = 0
        longest = 1
        needle = file_lower(trim(d%search))
        allocate(map(size(d%entries)))
        do i = 1, size(d%entries)
            if (index(file_lower(d%entries(i)%name), needle) == 0) cycle
            n = n + 1
            map(n) = i
            longest = max(longest, len(d%entries(i)%name) + 3)
        end do
        allocate(character(longest) :: labels(n))
        selected = 0
        do i = 1, n
            labels(i) = d%entries(map(i))%name
            if (d%entries(map(i))%directory) labels(i) = "[" // trim(labels(i)) // "]"
            if (map(i) == d%selected) selected = i
        end do
        old = selected
        changed = list_box("files", labels, selected, go, width=UI_FILL, height=list_h, label="Files and folders")
        if (d%first_frame) then
            call ui_focus("files")
            d%first_frame = .false.
        end if
        if (selected > 0) then
            d%selected = map(selected)
            if (selected /= old .or. go) d%filename = d%entries(d%selected)%name
            if (go) call accept_name(d)
        end if
        call row_end()
        if (.not. compact) then
            if (n == 0 .and. d%directory) then
                call text("No folders inside. Choose this folder or go up.", &
                    style=UI_CAPTION, width=UI_FILL)
            else if (n == 0) then
                call text("No matching files. Change the filter or choose another folder.", &
                    style=UI_CAPTION, width=UI_FILL)
            else
                call text(ui_str(n) // " items", style=UI_CAPTION)
            end if
        end if
        call row_begin(gap)
        changed = .false.
        if (.not. d%directory) changed = checkbox("all-files", d%all_files, "All file types")
        changed = checkbox("hidden", d%hidden, "Hidden files") .or. changed
        if (changed) then
            next = d%folder
            call navigate(d, next)
        end if
        call row_end()
        if (.not. compact) call text(merge("Folder   ", "File name", d%directory), &
            style=UI_CAPTION)
        if (d%directory) then
            if (text_input("filename", d%filename, &
                placeholder="Empty: this folder. A name: the folder inside it", &
                submitted=submit, width=UI_FILL)) continue
        else
            if (text_input("filename", d%filename, placeholder="Choose a file or enter its path", &
                submitted=submit, width=UI_FILL)) continue
        end if
        if (submit) call accept_name(d)
        if (.not. compact .or. len(d%message) > 0) &
            call text(d%message, tone=UI_TONE_NEGATIVE, width=UI_FILL)
        call layout_available(w, h)
        call row_begin(gap)
        call text("", width=max(0.0, w - 172.0))
        if (button("cancel", "Cancel", width=80.0)) then
            d%active = .false.
            d%status = FILE_CANCELLED
        end if
        if (d%directory) then
            if (button("accept", "Choose", width=80.0, emphasis=UI_EMPHASIS_PRIMARY)) then
                if (len_trim(d%filename) == 0) then
                    call accept_folder(d, d%folder)
                else
                    call accept_folder(d, file_join(d%folder, trim(d%filename)))
                end if
            end if
        else if (button("accept", "Open", width=80.0, emphasis=UI_EMPHASIS_PRIMARY, &
            enabled=len_trim(d%filename) > 0)) then
            call accept_name(d)
        end if
        call row_end()
        call dialog_end()
    end subroutine
end module fortui_file_dialog
