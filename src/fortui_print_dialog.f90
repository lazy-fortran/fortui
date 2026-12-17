module fortui_print_dialog
    !! The print dialog: printer, paper, copies, pages, both sides and colour.
    !! The application opens it, composes it every frame while it is open,
    !! and prints the job it gives back:
    !!
    !!     call print_dialog_open(dlg, "Report.docx", pages=12)
    !!     ...
    !!     if (print_dialog_show(dlg)) call print_document(dlg%job, pdf, "application/pdf", res)
    !!
    !! Printers and their paper are asked from the print server when the
    !! dialog opens and when another printer is chosen, which takes
    !! milliseconds for a local server.
    use fortui_print, only: print_printer_t, print_caps_t, print_job_t, print_result_t, &
        print_printers, print_capabilities, print_media_label, PRINT_OK
    use fortui_controls, only: modal_begin, modal_end, dropdown
    use fortui_layout, only: row_begin, row_end
    use fortui_widgets, only: text, button, checkbox, text_input
    use fortui_fields, only: number_input
    use fortui_frame, only: UI_EMPHASIS_PRIMARY, UI_TONE_NEGATIVE, UI_CAPTION
    use fortui_core, only: ui_shortcut
    implicit none
    private

    public :: print_dialog_t, print_dialog_open, print_dialog_show

    type :: print_dialog_t
        !! Open while it is shown; `job` holds the choices once Print was pressed.
        logical :: active = .false.
        type(print_job_t) :: job
        character(len=:), allocatable :: title, pages_text, message
        integer :: pages = 0
        type(print_printer_t), allocatable :: printers(:)
        type(print_caps_t) :: caps
        integer :: printer = 0, paper = 0
        real :: copies = 1.0
        logical :: two_sided = .false., colour = .true.
    end type print_dialog_t


contains

    subroutine print_dialog_open(dlg, title, pages, paper, printers)
        !! Open the dialog for a document named `title` of `pages` pages;
        !! `paper` is the PWG name of the paper to choose first where the
        !! printer has it ("iso_a4_210x297mm" by default). `printers` (queue
        !! names or IPP URIs) replaces the print server's list.
        type(print_dialog_t), intent(inout) :: dlg
        character(*), intent(in) :: title
        integer, intent(in), optional :: pages
        character(*), intent(in), optional :: paper, printers(:)
        type(print_result_t) :: res
        integer :: k
        dlg%active = .true.
        dlg%title = title
        dlg%pages = 0
        if (present(pages)) dlg%pages = pages
        dlg%pages_text = ""
        dlg%message = ""
        dlg%copies = 1.0
        if (present(printers)) then
            if (allocated(dlg%printers)) deallocate (dlg%printers)
            allocate (dlg%printers(size(printers)))
            do k = 1, size(printers)
                dlg%printers(k)%name = trim(printers(k))
            end do
            res%status = PRINT_OK
        else
            call print_printers(dlg%printers, res)
        end if
        dlg%printer = 0
        if (res%status /= PRINT_OK .or. .not. allocated(dlg%printers)) then
            dlg%message = "No printers: " // res%message
            if (.not. allocated(dlg%printers)) allocate (dlg%printers(0))
            return
        end if
        if (size(dlg%printers) == 0) dlg%message = "No printers are set up."
        do k = 1, size(dlg%printers)
            if (dlg%printers(k)%is_default) dlg%printer = k
        end do
        if (dlg%printer == 0 .and. size(dlg%printers) > 0) dlg%printer = 1
        if (present(paper)) then
            call load_caps(dlg, paper)
        else
            call load_caps(dlg, "iso_a4_210x297mm")
        end if
    end subroutine print_dialog_open

    logical function print_dialog_show(dlg) result(accepted)
        !! Compose the open dialog; true in the frame Print was pressed, with
        !! `dlg%job` set. Cancel and Escape close it.
        type(print_dialog_t), intent(inout) :: dlg
        character(len=96), allocatable :: names(:), papers(:)
        integer :: k, first, last
        character(len=:), allocatable :: wanted
        logical :: ready
        accepted = .false.
        if (.not. dlg%active) return
        call modal_begin("print", "Print " // dlg%title, 460.0, 330.0)
        allocate (names(size(dlg%printers)))
        do k = 1, size(dlg%printers)
            names(k) = dlg%printers(k)%name
            if (allocated(dlg%printers(k)%info)) then
                if (len(dlg%printers(k)%info) > 0) names(k) = dlg%printers(k)%info
            end if
        end do
        call row_begin(gap=8.0, height=32.0)
        call text("Printer", width=90.0)
        if (dropdown("printer", names, dlg%printer, width=330.0, enabled=size(names) > 0)) then
            wanted = ""
            if (dlg%paper > 0) wanted = dlg%caps%media(dlg%paper)%name
            call load_caps(dlg, wanted)
        end if
        call row_end()
        if (allocated(dlg%caps%media)) then
            allocate (papers(size(dlg%caps%media)))
            do k = 1, size(papers)
                papers(k) = dlg%caps%media(k)%label
            end do
        else
            allocate (papers(0))
        end if
        call row_begin(gap=8.0, height=32.0)
        call text("Paper", width=90.0)
        if (dropdown("paper", papers, dlg%paper, width=330.0, enabled=size(papers) > 0)) continue
        call row_end()
        call row_begin(gap=8.0, height=32.0)
        call text("Copies", width=90.0)
        if (number_input("copies", dlg%copies, min_value=1.0, max_value=999.0, width=90.0)) continue
        call row_end()
        call row_begin(gap=8.0, height=32.0)
        call text("Pages", width=90.0)
        if (text_input("pages", dlg%pages_text, placeholder="All", width=160.0)) continue
        if (dlg%pages > 0) call text("of " // itoa(dlg%pages), style=UI_CAPTION)
        call row_end()
        call row_begin(gap=16.0, height=32.0)
        if (checkbox("sides", dlg%two_sided, label="Both sides")) continue
        if (checkbox("colour", dlg%colour, label="Colour", enabled=dlg%caps%color)) continue
        call row_end()
        call page_range(dlg%pages_text, first, last, ready)
        if (len(dlg%message) > 0) then
            call text(dlg%message, tone=UI_TONE_NEGATIVE)
        else if (.not. ready) then
            call text("Pages as 3 or 2-5", tone=UI_TONE_NEGATIVE)
        end if
        call row_begin(gap=8.0)
        if (button("print-ok", "Print", emphasis=UI_EMPHASIS_PRIMARY, &
            enabled=ready .and. dlg%printer > 0 .and. dlg%paper > 0)) then
            dlg%job = print_job_t()
            dlg%job%printer = dlg%printers(dlg%printer)%name
            dlg%job%title = dlg%title
            dlg%job%media = dlg%caps%media(dlg%paper)%name
            dlg%job%copies = max(1, nint(dlg%copies))
            dlg%job%color = dlg%colour .and. dlg%caps%color
            dlg%job%first_page = first
            dlg%job%last_page = last
            dlg%job%sides = trim(merge("two-sided-long-edge", "one-sided          ", dlg%two_sided))
            dlg%active = .false.
            accepted = .true.
        end if
        if (button("print-cancel", "Cancel") .or. ui_shortcut("Escape")) dlg%active = .false.
        call row_end()
        call modal_end()
    end function print_dialog_show

    subroutine load_caps(dlg, paper)
        !! The chosen printer's paper, `paper` chosen where it has it.
        type(print_dialog_t), intent(inout) :: dlg
        character(*), intent(in) :: paper
        type(print_result_t) :: res
        integer :: k
        dlg%paper = 0
        dlg%message = ""
        if (dlg%printer < 1 .or. dlg%printer > size(dlg%printers)) return
        call print_capabilities(dlg%printers(dlg%printer)%name, dlg%caps, res)
        if (res%status /= PRINT_OK) then
            dlg%message = "The printer does not answer: " // res%message
            return
        end if
        if (.not. allocated(dlg%caps%media)) return
        do k = 1, size(dlg%caps%media)
            if (.not. allocated(dlg%caps%media(k)%label)) dlg%caps%media(k)%label = &
                print_media_label(dlg%caps%media(k)%name, dlg%caps%media(k)%width, dlg%caps%media(k)%length)
            if (dlg%caps%media(k)%borderless) cycle
            if (dlg%caps%media(k)%name == paper .and. dlg%paper == 0) dlg%paper = k
        end do
        if (dlg%paper == 0 .and. size(dlg%caps%media) > 0) dlg%paper = 1
    end subroutine load_caps

    subroutine page_range(s, first, last, ok)
        !! "" all pages, "3" one page, "2-5" pages 2 to 5.
        character(*), intent(in) :: s
        integer, intent(out) :: first, last
        logical, intent(out) :: ok
        integer :: dash, ios
        first = 0
        last = 0
        ok = .true.
        if (len_trim(s) == 0) return
        dash = index(s, "-")
        if (dash == 0) then
            read (s, *, iostat=ios) first
            last = first
        else
            read (s(1:dash - 1), *, iostat=ios) first
            if (ios == 0) read (s(dash + 1:), *, iostat=ios) last
        end if
        ok = ios == 0 .and. first >= 1 .and. last >= first
        if (.not. ok) then
            first = 0
            last = 0
        end if
    end subroutine page_range

    function itoa(v) result(s)
        integer, intent(in) :: v
        character(len=:), allocatable :: s
        character(len=16) :: buf
        write (buf, '(i0)') v
        s = trim(buf)
    end function itoa

end module fortui_print_dialog
