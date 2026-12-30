module fortui_icon_sets
    !! The icon sets `fortui icons fetch` installs: for each freedesktop name
    !! the upstream file at a pinned commit, and the SHA-256 of all files of a
    !! set in this order. No icon art is in this repository.
    !!
    !! Fluent UI System Icons (MIT), regular at 20 px, for the fluent looks;
    !! Chicago95 (GPL-3.0+/MIT), PNG at 16 to 48 px, for classic.
    implicit none
    private

    public :: icon_set_t, icon_file_t, icon_set_named

    type :: icon_file_t
        !! Freedesktop name, size in pixels, folder in the installed theme and
        !! the path in the upstream repository.
        character(len=:), allocatable :: name, folder, path
        integer :: size = 0
    end type icon_file_t

    type :: icon_set_t
        !! Theme name, upstream repository (GitHub owner/name), commit, the
        !! SHA-256 of its files in order, its licence and the file stating it.
        character(len=:), allocatable :: theme, repo, commit, sha256, licence, licence_path
        logical :: scalable = .false.
        type(icon_file_t), allocatable :: files(:)
    end type icon_set_t

contains

    function icon_set_named(name, ok) result(set)
        !! The set `name` (fluent or chicago95).
        character(*), intent(in) :: name
        logical, intent(out) :: ok
        type(icon_set_t) :: set
        ok = .true.
        select case (name)
        case ('fluent')
            set = fluent()
        case ('chicago95')
            set = chicago95()
        case default
            ok = .false.
        end select
    end function icon_set_named

    function fluent() result(s)
        type(icon_set_t) :: s
        s%theme = 'FluentSystemIcons'
        s%repo = 'microsoft/fluentui-system-icons'
        s%commit = 'acc9fdaa5aa29883ff9acf9b5c944c18d2eb7331'
        s%sha256 = '3cc28a03cb06dee780c5f3ae2c187bf304027dc23676e92e3bf86ddeb1faebcd'
        s%licence = 'MIT'
        s%licence_path = 'LICENSE'
        s%scalable = .true.
        s%files = [ &
            f('object-select', 20, '20x20/actions', &
            'assets/Checkmark/SVG/ic_fluent_checkmark_20_regular.svg'), &
            f('dialog-ok', 20, '20x20/actions', &
            'assets/Checkmark/SVG/ic_fluent_checkmark_20_regular.svg'), &
            f('window-close', 20, '20x20/actions', &
            'assets/Dismiss/SVG/ic_fluent_dismiss_20_regular.svg'), &
            f('dialog-cancel', 20, '20x20/actions', &
            'assets/Dismiss/SVG/ic_fluent_dismiss_20_regular.svg'), &
            f('list-add', 20, '20x20/actions', &
            'assets/Add/SVG/ic_fluent_add_20_regular.svg'), &
            f('list-remove', 20, '20x20/actions', &
            'assets/Subtract/SVG/ic_fluent_subtract_20_regular.svg'), &
            f('pan-down', 20, '20x20/actions', &
            'assets/Chevron Down/SVG/ic_fluent_chevron_down_20_regular.svg'), &
            f('pan-up', 20, '20x20/actions', &
            'assets/Chevron Up/SVG/ic_fluent_chevron_up_20_regular.svg'), &
            f('pan-start', 20, '20x20/actions', &
            'assets/Chevron Left/SVG/ic_fluent_chevron_left_20_regular.svg'), &
            f('pan-end', 20, '20x20/actions', &
            'assets/Chevron Right/SVG/ic_fluent_chevron_right_20_regular.svg'), &
            f('edit-find', 20, '20x20/actions', &
            'assets/Search/SVG/ic_fluent_search_20_regular.svg'), &
            f('open-menu', 20, '20x20/actions', &
            'assets/Navigation/SVG/ic_fluent_navigation_20_regular.svg'), &
            f('view-more', 20, '20x20/actions', &
            'assets/More Horizontal/SVG/ic_fluent_more_horizontal_20_regular.svg'), &
            f('view-filter', 20, '20x20/actions', &
            'assets/Filter/SVG/ic_fluent_filter_20_regular.svg'), &
            f('go-up', 20, '20x20/actions', &
            'assets/Arrow Up/SVG/ic_fluent_arrow_up_20_regular.svg'), &
            f('go-down', 20, '20x20/actions', &
            'assets/Arrow Down/SVG/ic_fluent_arrow_down_20_regular.svg'), &
            f('go-previous', 20, '20x20/actions', &
            'assets/Arrow Left/SVG/ic_fluent_arrow_left_20_regular.svg'), &
            f('go-next', 20, '20x20/actions', &
            'assets/Arrow Right/SVG/ic_fluent_arrow_right_20_regular.svg'), &
            f('go-top', 20, '20x20/actions', &
            'assets/Arrow Upload/SVG/ic_fluent_arrow_upload_20_regular.svg'), &
            f('go-bottom', 20, '20x20/actions', &
            'assets/Arrow Download/SVG/ic_fluent_arrow_download_20_regular.svg'), &
            f('edit-undo', 20, '20x20/actions', &
            'assets/Arrow Undo/SVG/ic_fluent_arrow_undo_20_regular.svg'), &
            f('edit-redo', 20, '20x20/actions', &
            'assets/Arrow Redo/SVG/ic_fluent_arrow_redo_20_regular.svg'), &
            f('dialog-information', 20, '20x20/actions', &
            'assets/Info/SVG/ic_fluent_info_20_regular.svg'), &
            f('help-about', 20, '20x20/actions', &
            'assets/Info/SVG/ic_fluent_info_20_regular.svg'), &
            f('dialog-warning', 20, '20x20/actions', &
            'assets/Warning/SVG/ic_fluent_warning_20_regular.svg'), &
            f('dialog-error', 20, '20x20/actions', &
            'assets/Error Circle/SVG/ic_fluent_error_circle_20_regular.svg'), &
            f('mail-send', 20, '20x20/actions', &
            'assets/Send/SVG/ic_fluent_send_20_regular.svg'), &
            f('draw-freehand', 20, '20x20/actions', &
            'assets/Pen/SVG/ic_fluent_pen_20_regular.svg'), &
            f('draw-eraser', 20, '20x20/actions', &
            'assets/Eraser/SVG/ic_fluent_eraser_20_regular.svg'), &
            f('view-reveal', 20, '20x20/actions', &
            'assets/Eye/SVG/ic_fluent_eye_20_regular.svg'), &
            f('changes-prevent', 20, '20x20/actions', &
            'assets/Lock Closed/SVG/ic_fluent_lock_closed_20_regular.svg'), &
            f('avatar-default', 20, '20x20/actions', &
            'assets/Person/SVG/ic_fluent_person_20_regular.svg'), &
            f('system-users', 20, '20x20/actions', &
            'assets/People/SVG/ic_fluent_people_20_regular.svg'), &
            f('internet-chat', 20, '20x20/actions', &
            'assets/Chat/SVG/ic_fluent_chat_20_regular.svg'), &
            f('applications-internet', 20, '20x20/actions', &
            'assets/Globe/SVG/ic_fluent_globe_20_regular.svg'), &
            f('vcs-branch', 20, '20x20/actions', &
            'assets/Branch/SVG/ic_fluent_branch_20_regular.svg'), &
            f('vcs-merge', 20, '20x20/actions', &
            'assets/Merge/SVG/ic_fluent_merge_20_regular.svg'), &
            f('view-refresh', 20, '20x20/actions', &
            'assets/Arrow Clockwise/SVG/ic_fluent_arrow_clockwise_20_regular.svg'), &
            f('edit-delete', 20, '20x20/actions', &
            'assets/Delete/SVG/ic_fluent_delete_20_regular.svg'), &
            f('preferences-system', 20, '20x20/actions', &
            'assets/Settings/SVG/ic_fluent_settings_20_regular.svg'), &
            f('go-home', 20, '20x20/actions', &
            'assets/Home/SVG/ic_fluent_home_20_regular.svg'), &
            f('emblem-favorite', 20, '20x20/actions', &
            'assets/Star/SVG/ic_fluent_star_20_regular.svg'), &
            f('package-x-generic', 20, '20x20/actions', &
            'assets/Cube/SVG/ic_fluent_cube_20_regular.svg'), &
            f('applications-science', 20, '20x20/actions', &
            'assets/Beaker/SVG/ic_fluent_beaker_20_regular.svg'), &
            f('preferences-desktop-locale', 20, '20x20/actions', &
            'assets/Translate/SVG/ic_fluent_translate_20_regular.svg'), &
            f('document-new', 20, '20x20/actions', &
            'assets/Document Add/SVG/ic_fluent_document_add_20_regular.svg'), &
            f('document-save', 20, '20x20/actions', &
            'assets/Save/SVG/ic_fluent_save_20_regular.svg'), &
            f('folder', 20, '20x20/actions', &
            'assets/Folder/SVG/ic_fluent_folder_20_regular.svg'), &
            f('document-open', 20, '20x20/actions', &
            'assets/Folder Open/SVG/ic_fluent_folder_open_20_regular.svg'), &
            f('format-text-bold', 20, '20x20/actions', &
            'assets/Text Bold/SVG/ic_fluent_text_bold_20_regular.svg'), &
            f('format-text-italic', 20, '20x20/actions', &
            'assets/Text Italic/SVG/ic_fluent_text_italic_20_regular.svg'), &
            f('format-text-underline', 20, '20x20/actions', &
            'assets/Text Underline/SVG/ic_fluent_text_underline_20_regular.svg'), &
            f('format-justify-left', 20, '20x20/actions', &
            'assets/Text Align Left/SVG/ic_fluent_text_align_left_20_regular.svg'), &
            f('format-justify-center', 20, '20x20/actions', &
            'assets/Text Align Center/SVG/ic_fluent_text_align_center_20_regular.svg'), &
            f('format-justify-right', 20, '20x20/actions', &
            'assets/Text Align Right/SVG/ic_fluent_text_align_right_20_regular.svg'), &
            f('format-justify-fill', 20, '20x20/actions', &
            'assets/Text Align Justify/SVG/ic_fluent_text_align_justify_20_regular.svg'), &
            f('format-list-unordered', 20, '20x20/actions', &
            'assets/Text Bullet List LTR/SVG/ic_fluent_text_bullet_list_ltr_20_regular.svg'), &
            f('format-list-ordered', 20, '20x20/actions', &
            'assets/Text Number List LTR/SVG/ic_fluent_text_number_list_ltr_20_regular.svg'), &
            f('format-indent-more', 20, '20x20/actions', &
            'assets/Text Indent Increase LTR/SVG/ic_fluent_text_indent_increase_ltr_20_regular.svg'), &
            f('format-indent-less', 20, '20x20/actions', &
            'assets/Text Indent Decrease LTR/SVG/ic_fluent_text_indent_decrease_ltr_20_regular.svg'), &
            f('image-x-generic', 20, '20x20/actions', &
            'assets/Image/SVG/ic_fluent_image_20_regular.svg'), &
            f('insert-image', 20, '20x20/actions', &
            'assets/Image Add/SVG/ic_fluent_image_add_20_regular.svg'), &
            f('insert-table', 20, '20x20/actions', &
            'assets/Table/SVG/ic_fluent_table_20_regular.svg'), &
            f('zoom-in', 20, '20x20/actions', &
            'assets/Zoom In/SVG/ic_fluent_zoom_in_20_regular.svg'), &
            f('zoom-out', 20, '20x20/actions', &
            'assets/Zoom Out/SVG/ic_fluent_zoom_out_20_regular.svg'), &
            f('zoom-fit-best', 20, '20x20/actions', &
            'assets/Zoom Fit/SVG/ic_fluent_zoom_fit_20_regular.svg'), &
            f('zoom-original', 20, '20x20/actions', &
            'assets/Ratio One To One/SVG/ic_fluent_ratio_one_to_one_20_regular.svg'), &
            f('document-export', 20, '20x20/actions', &
            'assets/Arrow Export Up/SVG/ic_fluent_arrow_export_up_20_regular.svg'), &
            f('insert-page-break', 20, '20x20/actions', &
            'assets/Document Page Break/SVG/ic_fluent_document_page_break_20_regular.svg'), &
            f('edit-cut', 20, '20x20/actions', &
            'assets/Cut/SVG/ic_fluent_cut_20_regular.svg'), &
            f('edit-copy', 20, '20x20/actions', &
            'assets/Copy/SVG/ic_fluent_copy_20_regular.svg'), &
            f('edit-paste', 20, '20x20/actions', &
            'assets/Clipboard Paste/SVG/ic_fluent_clipboard_paste_20_regular.svg'), &
            f('document-print', 20, '20x20/actions', &
            'assets/Print/SVG/ic_fluent_print_20_regular.svg'), &
            f('object-rotate-left', 20, '20x20/actions', &
            'assets/Arrow Rotate Counterclockwise/SVG/ic_fluent_arrow_rotate_counterclockwise_20_regular.svg'), &
            f('object-rotate-right', 20, '20x20/actions', &
            'assets/Arrow Rotate Clockwise/SVG/ic_fluent_arrow_rotate_clockwise_20_regular.svg'), &
            f('object-flip-horizontal', 20, '20x20/actions', &
            'assets/Flip Horizontal/SVG/ic_fluent_flip_horizontal_20_regular.svg'), &
            f('object-flip-vertical', 20, '20x20/actions', &
            'assets/Flip Vertical/SVG/ic_fluent_flip_vertical_20_regular.svg'), &
            f('edit-select-all', 20, '20x20/actions', &
            'assets/Select All On/SVG/ic_fluent_select_all_on_20_regular.svg'), &
            f('media-playback-start', 20, '20x20/actions', &
            'assets/Play/SVG/ic_fluent_play_20_regular.svg'), &
            f('transform-move', 20, '20x20/actions', &
            'assets/Arrow Move/SVG/ic_fluent_arrow_move_20_regular.svg'), &
            f('select-rectangular', 20, '20x20/actions', &
            'assets/Select Object/SVG/ic_fluent_select_object_20_regular.svg'), &
            f('select-ellipse', 20, '20x20/actions', &
            'assets/Circle Hint/SVG/ic_fluent_circle_hint_20_regular.svg'), &
            f('select-lasso', 20, '20x20/actions', &
            'assets/Lasso/SVG/ic_fluent_lasso_20_regular.svg'), &
            f('select-magic-wand', 20, '20x20/actions', &
            'assets/Wand/SVG/ic_fluent_wand_20_regular.svg'), &
            f('image-crop', 20, '20x20/actions', &
            'assets/Crop/SVG/ic_fluent_crop_20_regular.svg'), &
            f('color-picker', 20, '20x20/actions', &
            'assets/Eyedropper/SVG/ic_fluent_eyedropper_20_regular.svg'), &
            f('object-straighten', 20, '20x20/actions', &
            'assets/Ruler/SVG/ic_fluent_ruler_20_regular.svg'), &
            f('view-statistics', 20, '20x20/actions', &
            'assets/Data Histogram/SVG/ic_fluent_data_histogram_20_regular.svg'), &
            f('image-resize', 20, '20x20/actions', &
            'assets/Resize Image/SVG/ic_fluent_resize_image_20_regular.svg'), &
            f('image-sharpen', 20, '20x20/actions', &
            'assets/Sparkle/SVG/ic_fluent_sparkle_20_regular.svg'), &
            f('color-management', 20, '20x20/actions', &
            'assets/Color/SVG/ic_fluent_color_20_regular.svg'), &
            f('edit-clear', 20, '20x20/actions', &
            'assets/Select All Off/SVG/ic_fluent_select_all_off_20_regular.svg'), &
            f('utilities-terminal', 20, '20x20/apps', &
            'assets/Window Console/SVG/ic_fluent_window_console_20_regular.svg'), &
            f('accessories-text-editor', 20, '20x20/apps', &
            'assets/Notepad/SVG/ic_fluent_notepad_20_regular.svg'), &
            f('x-office-document', 20, '20x20/mimetypes', &
            'assets/Document Text/SVG/ic_fluent_document_text_20_regular.svg'), &
            f('x-office-spreadsheet', 20, '20x20/mimetypes', &
            'assets/Table/SVG/ic_fluent_table_20_regular.svg'), &
            f('x-office-presentation', 20, '20x20/mimetypes', &
            'assets/Slide Text/SVG/ic_fluent_slide_text_20_regular.svg')]
    end function fluent

    function chicago95() result(s)
        type(icon_set_t) :: s
        s%theme = 'Chicago95'
        s%repo = 'grassmunk/Chicago95'
        s%commit = '5da19b8b1e2a886ebf6628403023d5fac3acc3ee'
        s%sha256 = '2135cba8315e1567095c7f9ebfd1e1e9ae0281f0432d73f055985a4f35d78051'
        s%licence = 'GPL-3.0+/MIT'
        s%licence_path = 'README.md'
        s%files = [ &
            f('object-select', 16, 'actions/16', 'Icons/Chicago95/actions/16/gtk-ok.png'), &
            f('window-close', 16, 'actions/16', 'Icons/Chicago95/actions/16/stock_no.png'), &
            f('list-add', 16, 'actions/16', 'Icons/Chicago95/actions/16/list-add.png'), &
            f('list-add', 22, 'actions/22', 'Icons/Chicago95/actions/22/list-add.png'), &
            f('list-add', 24, 'actions/24', 'Icons/Chicago95/actions/24/list-add.png'), &
            f('list-add', 32, 'actions/32', 'Icons/Chicago95/actions/32/list-add.png'), &
            f('list-add', 48, 'actions/48', 'Icons/Chicago95/actions/48/list-add.png'), &
            f('list-remove', 16, 'actions/16', 'Icons/Chicago95/actions/16/list-remove.png'), &
            f('list-remove', 22, 'actions/22', 'Icons/Chicago95/actions/22/list-remove.png'), &
            f('list-remove', 24, 'actions/24', 'Icons/Chicago95/actions/24/list-remove.png'), &
            f('list-remove', 32, 'actions/32', 'Icons/Chicago95/actions/32/list-remove.png'), &
            f('list-remove', 48, 'actions/48', 'Icons/Chicago95/actions/48/list-remove.png'), &
            f('pan-down', 16, 'actions/16', 'Icons/Chicago95/actions/16/pan-down.png'), &
            f('pan-up', 16, 'actions/16', 'Icons/Chicago95/actions/16/pan-up.png'), &
            f('pan-start', 16, 'actions/16', 'Icons/Chicago95/actions/16/pan-start.png'), &
            f('pan-end', 16, 'actions/16', 'Icons/Chicago95/actions/16/pan-end.png'), &
            f('edit-find', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-find.png'), &
            f('edit-find', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-find.png'), &
            f('edit-find', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-find.png'), &
            f('edit-find', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-find.png'), &
            f('edit-find', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-find.png'), &
            f('open-menu', 16, 'actions/16', 'Icons/Chicago95/actions/16/open-menu.png'), &
            f('open-menu', 24, 'actions/24', 'Icons/Chicago95/actions/24/open-menu.png'), &
            f('view-more', 16, 'actions/16', 'Icons/Chicago95/actions/16/view-more.png'), &
            f('view-filter', 16, 'actions/16', 'Icons/Chicago95/actions/16/view-filter.png'), &
            f('go-up', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-up.png'), &
            f('go-up', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-up.png'), &
            f('go-up', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-up.png'), &
            f('go-up', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-up.png'), &
            f('go-up', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-up.png'), &
            f('go-down', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-down.png'), &
            f('go-down', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-down.png'), &
            f('go-down', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-down.png'), &
            f('go-down', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-down.png'), &
            f('go-down', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-down.png'), &
            f('go-previous', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-previous.png'), &
            f('go-previous', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-previous.png'), &
            f('go-previous', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-previous.png'), &
            f('go-previous', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-previous.png'), &
            f('go-previous', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-previous.png'), &
            f('go-next', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-next.png'), &
            f('go-next', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-next.png'), &
            f('go-next', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-next.png'), &
            f('go-next', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-next.png'), &
            f('go-next', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-next.png'), &
            f('edit-undo', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-undo.png'), &
            f('edit-undo', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-undo.png'), &
            f('edit-undo', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-undo.png'), &
            f('edit-undo', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-undo.png'), &
            f('edit-undo', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-undo.png'), &
            f('edit-redo', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-redo.png'), &
            f('edit-redo', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-redo.png'), &
            f('edit-redo', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-redo.png'), &
            f('edit-redo', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-redo.png'), &
            f('edit-redo', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-redo.png'), &
            f('dialog-information', 16, 'status/16', 'Icons/Chicago95/status/16/dialog-information.png'), &
            f('dialog-information', 22, 'status/22', 'Icons/Chicago95/status/22/dialog-information.png'), &
            f('dialog-information', 24, 'status/24', 'Icons/Chicago95/status/24/dialog-information.png'), &
            f('dialog-information', 32, 'status/32', 'Icons/Chicago95/status/32/dialog-information.png'), &
            f('dialog-information', 48, 'status/48', 'Icons/Chicago95/actions/48/help-info.png'), &
            f('dialog-warning', 16, 'status/16', 'Icons/Chicago95/status/16/dialog-warning.png'), &
            f('dialog-warning', 22, 'status/22', 'Icons/Chicago95/status/22/dialog-warning.png'), &
            f('dialog-warning', 24, 'status/24', 'Icons/Chicago95/status/24/dialog-warning.png'), &
            f('dialog-warning', 32, 'status/32', 'Icons/Chicago95/status/32/dialog-warning.png'), &
            f('dialog-warning', 48, 'status/48', 'Icons/Chicago95/status/48/dialog-warning.png'), &
            f('dialog-error', 16, 'status/16', 'Icons/Chicago95/status/16/dialog-error.png'), &
            f('dialog-error', 22, 'status/22', 'Icons/Chicago95/status/22/dialog-error.png'), &
            f('dialog-error', 24, 'status/24', 'Icons/Chicago95/status/24/dialog-error.png'), &
            f('dialog-error', 32, 'status/32', 'Icons/Chicago95/status/32/dialog-error.png'), &
            f('dialog-error', 48, 'status/48', 'Icons/Chicago95/status/48/dialog-error.png'), &
            f('mail-send', 16, 'actions/16', 'Icons/Chicago95/actions/16/mail-send.png'), &
            f('mail-send', 22, 'actions/22', 'Icons/Chicago95/actions/22/mail-send.png'), &
            f('mail-send', 24, 'actions/24', 'Icons/Chicago95/actions/24/mail-send.png'), &
            f('mail-send', 32, 'actions/32', 'Icons/Chicago95/actions/32/mail-send.png'), &
            f('draw-freehand', 22, 'tools/22', 'Icons/Chicago95/tools/22/draw-freehand.png'), &
            f('draw-freehand', 24, 'actions/24', 'Icons/Chicago95/actions/24/draw-freehand.png'), &
            f('draw-eraser', 24, 'actions/24', 'Icons/Chicago95/actions/24/draw-eraser.png'), &
            f('changes-prevent', 16, 'status/16', 'Icons/Chicago95/status/16/locked.png'), &
            f('changes-prevent', 22, 'status/22', 'Icons/Chicago95/status/22/locked.png'), &
            f('changes-prevent', 24, 'status/24', 'Icons/Chicago95/status/24/locked.png'), &
            f('changes-prevent', 32, 'status/32', 'Icons/Chicago95/status/32/locked.png'), &
            f('avatar-default', 16, 'status/16', 'Icons/Chicago95/status/16/avatar-default.png'), &
            f('avatar-default', 24, 'status/24', 'Icons/Chicago95/status/24/avatar-default.png'), &
            f('avatar-default', 32, 'status/32', 'Icons/Chicago95/status/32/avatar-default.png'), &
            f('avatar-default', 48, 'status/48', 'Icons/Chicago95/status/48/avatar-default.png'), &
            f('system-users', 16, 'apps/16', 'Icons/Chicago95/apps/16/system-users.png'), &
            f('system-users', 22, 'apps/22', 'Icons/Chicago95/apps/22/system-users.png'), &
            f('system-users', 24, 'apps/24', 'Icons/Chicago95/apps/24/system-users.png'), &
            f('system-users', 32, 'apps/32', 'Icons/Chicago95/apps/32/system-users.png'), &
            f('system-users', 48, 'apps/48', 'Icons/Chicago95/apps/48/system-users.png'), &
            f('applications-internet', 16, 'categories/16', 'Icons/Chicago95/categories/16/applications-accessories.png'), &
            f('applications-internet', 22, 'categories/22', 'Icons/Chicago95/categories/22/applications-internet.png'), &
            f('applications-internet', 24, 'categories/24', 'Icons/Chicago95/categories/24/applications-internet.png'), &
            f('applications-internet', 32, 'categories/32', 'Icons/Chicago95/categories/32/applications-internet.png'), &
            f('applications-internet', 48, 'categories/48', 'Icons/Chicago95/categories/48/applications-internet.png'), &
            f('view-refresh', 16, 'actions/16', 'Icons/Chicago95/actions/16/view-refresh.png'), &
            f('view-refresh', 22, 'actions/22', 'Icons/Chicago95/actions/22/view-refresh.png'), &
            f('view-refresh', 24, 'actions/24', 'Icons/Chicago95/actions/24/view-refresh.png'), &
            f('view-refresh', 32, 'actions/32', 'Icons/Chicago95/actions/32/view-refresh.png'), &
            f('view-refresh', 48, 'actions/48', 'Icons/Chicago95/actions/48/view-refresh.png'), &
            f('edit-delete', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-delete.png'), &
            f('edit-delete', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-delete.png'), &
            f('edit-delete', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-delete.png'), &
            f('edit-delete', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-delete.png'), &
            f('edit-delete', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-delete.png'), &
            f('preferences-system', 16, 'apps/16', 'Icons/Chicago95/apps/16/gnome-desktop-config.png'), &
            f('preferences-system', 22, 'categories/22', 'Icons/Chicago95/categories/22/preferences-system.png'), &
            f('preferences-system', 24, 'apps/24', 'Icons/Chicago95/apps/24/preferences-desktop.png'), &
            f('preferences-system', 32, 'apps/32', 'Icons/Chicago95/apps/32/gnome-desktop-config.png'), &
            f('preferences-system', 48, 'categories/48', 'Icons/Chicago95/categories/48/preferences-system.png'), &
            f('go-home', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-home.png'), &
            f('go-home', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-home.png'), &
            f('go-home', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-home.png'), &
            f('go-home', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-home.png'), &
            f('go-home', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-home.png'), &
            f('emblem-favorite', 16, 'emblems/16', 'Icons/Chicago95/emblems/16/emblem-favorite.png'), &
            f('emblem-favorite', 22, 'emblems/22', 'Icons/Chicago95/emblems/22/emblem-favorite.png'), &
            f('emblem-favorite', 24, 'emblems/24', 'Icons/Chicago95/emblems/24/emblem-favorite.png'), &
            f('emblem-favorite', 32, 'emblems/32', 'Icons/Chicago95/emblems/32/emblem-favorite.png'), &
            f('emblem-favorite', 48, 'emblems/48', 'Icons/Chicago95/emblems/48/emblem-favorite.png'), &
            f('package-x-generic', 16, 'mimes/16', 'Icons/Chicago95/mimes/16/package-x-generic.png'), &
            f('package-x-generic', 22, 'mimes/22', 'Icons/Chicago95/mimes/22/package-x-generic.png'), &
            f('package-x-generic', 24, 'mimes/24', 'Icons/Chicago95/mimes/24/package-x-generic.png'), &
            f('package-x-generic', 32, 'mimes/32', 'Icons/Chicago95/mimes/32/package-x-generic.png'), &
            f('package-x-generic', 48, 'mimes/48', 'Icons/Chicago95/mimes/48/package-x-generic.png'), &
            f('applications-science', 16, 'categories/16', 'Icons/Chicago95/categories/16/applications-science.png'), &
            f('applications-science', 22, 'categories/22', 'Icons/Chicago95/categories/22/applications-science.png'), &
            f('applications-science', 24, 'categories/24', 'Icons/Chicago95/categories/24/applications-science.png'), &
            f('applications-science', 32, 'categories/32', 'Icons/Chicago95/categories/32/applications-science.png'), &
            f('applications-science', 48, 'categories/48', 'Icons/Chicago95/categories/48/applications-accessories.png'), &
            f('preferences-desktop-locale', 16, 'apps/16', 'Icons/Chicago95/apps/16/preferences-desktop-locale.png'), &
            f('preferences-desktop-locale', 22, 'apps/22', 'Icons/Chicago95/apps/22/preferences-desktop-locale.png'), &
            f('preferences-desktop-locale', 24, 'apps/24', 'Icons/Chicago95/apps/24/preferences-desktop-locale.png'), &
            f('preferences-desktop-locale', 32, 'apps/32', 'Icons/Chicago95/apps/32/preferences-desktop-locale.png'), &
            f('preferences-desktop-locale', 48, 'apps/48', 'Icons/Chicago95/apps/48/preferences-desktop-locale.png'), &
            f('document-new', 16, 'actions/16', 'Icons/Chicago95/actions/16/document-new.png'), &
            f('document-new', 22, 'actions/22', 'Icons/Chicago95/actions/22/document-new.png'), &
            f('document-new', 24, 'actions/24', 'Icons/Chicago95/actions/24/document-new.png'), &
            f('document-new', 32, 'actions/32', 'Icons/Chicago95/actions/32/document-new.png'), &
            f('document-new', 48, 'actions/48', 'Icons/Chicago95/actions/48/document-new.png'), &
            f('document-save', 16, 'actions/16', 'Icons/Chicago95/actions/16/document-save.png'), &
            f('document-save', 22, 'actions/22', 'Icons/Chicago95/actions/22/document-save.png'), &
            f('document-save', 24, 'actions/24', 'Icons/Chicago95/actions/24/document-save.png'), &
            f('document-save', 32, 'actions/32', 'Icons/Chicago95/actions/32/document-save.png'), &
            f('document-save', 48, 'actions/48', 'Icons/Chicago95/actions/48/document-save.png'), &
            f('folder', 16, 'places/16', 'Icons/Chicago95/places/16/folder.png'), &
            f('folder', 22, 'places/22', 'Icons/Chicago95/places/22/folder.png'), &
            f('folder', 24, 'places/24', 'Icons/Chicago95/places/24/folder.png'), &
            f('folder', 32, 'places/32', 'Icons/Chicago95/places/32/folder.png'), &
            f('folder', 48, 'places/48', 'Icons/Chicago95/places/48/folder.png'), &
            f('format-text-bold', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-text-bold.png'), &
            f('format-text-bold', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-text-bold.png'), &
            f('format-text-bold', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-text-bold.png'), &
            f('format-text-bold', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-text-bold.png'), &
            f('format-text-bold', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-text-bold.png'), &
            f('format-text-italic', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-text-italic.png'), &
            f('format-text-italic', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-text-italic.png'), &
            f('format-text-italic', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-text-italic.png'), &
            f('format-text-italic', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-text-italic.png'), &
            f('format-text-italic', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-text-italic.png'), &
            f('format-text-underline', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-text-underline.png'), &
            f('format-text-underline', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-text-underline.png'), &
            f('format-text-underline', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-text-underline.png'), &
            f('format-text-underline', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-text-underline.png'), &
            f('format-text-underline', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-text-underline.png'), &
            f('format-justify-left', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-justify-left.png'), &
            f('format-justify-left', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-justify-left.png'), &
            f('format-justify-left', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-justify-left.png'), &
            f('format-justify-left', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-justify-left.png'), &
            f('format-justify-left', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-justify-left.png'), &
            f('format-justify-center', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-justify-center.png'), &
            f('format-justify-center', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-justify-center.png'), &
            f('format-justify-center', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-justify-center.png'), &
            f('format-justify-center', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-justify-center.png'), &
            f('format-justify-center', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-justify-center.png'), &
            f('format-justify-right', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-justify-right.png'), &
            f('format-justify-right', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-justify-right.png'), &
            f('format-justify-right', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-justify-right.png'), &
            f('format-justify-right', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-justify-right.png'), &
            f('format-justify-right', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-justify-right.png'), &
            f('format-justify-fill', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-justify-fill.png'), &
            f('format-justify-fill', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-justify-fill.png'), &
            f('format-justify-fill', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-justify-fill.png'), &
            f('format-justify-fill', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-justify-fill.png'), &
            f('format-justify-fill', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-justify-fill.png'), &
            f('format-indent-more', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-indent-more.png'), &
            f('format-indent-more', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-indent-more.png'), &
            f('format-indent-more', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-indent-more.png'), &
            f('format-indent-more', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-indent-more.png'), &
            f('format-indent-more', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-indent-more.png'), &
            f('format-indent-less', 16, 'actions/16', 'Icons/Chicago95/actions/16/format-indent-less.png'), &
            f('format-indent-less', 22, 'actions/22', 'Icons/Chicago95/actions/22/format-indent-less.png'), &
            f('format-indent-less', 24, 'actions/24', 'Icons/Chicago95/actions/24/format-indent-less.png'), &
            f('format-indent-less', 32, 'actions/32', 'Icons/Chicago95/actions/32/format-indent-less.png'), &
            f('format-indent-less', 48, 'actions/48', 'Icons/Chicago95/actions/48/format-indent-less.png'), &
            f('image-x-generic', 16, 'mimes/16', 'Icons/Chicago95/mimes/16/image-x-generic.png'), &
            f('image-x-generic', 22, 'mimes/22', 'Icons/Chicago95/mimes/22/image-x-generic.png'), &
            f('image-x-generic', 24, 'mimes/24', 'Icons/Chicago95/mimes/24/image-x-generic.png'), &
            f('image-x-generic', 32, 'mimes/32', 'Icons/Chicago95/mimes/32/image-x-generic.png'), &
            f('image-x-generic', 48, 'mimes/48', 'Icons/Chicago95/mimes/48/image-x-generic.png'), &
            f('zoom-in', 16, 'actions/16', 'Icons/Chicago95/actions/16/zoom-in.png'), &
            f('zoom-in', 22, 'actions/22', 'Icons/Chicago95/actions/22/zoom-in.png'), &
            f('zoom-in', 24, 'actions/24', 'Icons/Chicago95/actions/24/zoom-in.png'), &
            f('zoom-in', 32, 'actions/32', 'Icons/Chicago95/actions/32/zoom-in.png'), &
            f('zoom-in', 48, 'actions/48', 'Icons/Chicago95/actions/48/zoom-in.png'), &
            f('zoom-out', 16, 'actions/16', 'Icons/Chicago95/actions/16/zoom-out.png'), &
            f('zoom-out', 22, 'actions/22', 'Icons/Chicago95/actions/22/zoom-out.png'), &
            f('zoom-out', 24, 'actions/24', 'Icons/Chicago95/actions/24/zoom-out.png'), &
            f('zoom-out', 32, 'actions/32', 'Icons/Chicago95/actions/32/zoom-out.png'), &
            f('zoom-out', 48, 'actions/48', 'Icons/Chicago95/actions/48/zoom-out.png'), &
            f('document-export', 16, 'actions/16', 'Icons/Chicago95/actions/16/document-export.png'), &
            f('document-export', 22, 'actions/22', 'Icons/Chicago95/actions/22/document-export.png'), &
            f('document-export', 24, 'actions/24', 'Icons/Chicago95/actions/24/document-export.png'), &
            f('document-export', 32, 'actions/32', 'Icons/Chicago95/actions/32/document-export.png'), &
            f('document-export', 48, 'actions/48', 'Icons/Chicago95/actions/48/document-export.png'), &
            f('edit-cut', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-cut.png'), &
            f('edit-cut', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-cut.png'), &
            f('edit-cut', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-cut.png'), &
            f('edit-cut', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-cut.png'), &
            f('edit-cut', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-cut.png'), &
            f('edit-copy', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-copy.png'), &
            f('edit-copy', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-copy.png'), &
            f('edit-copy', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-copy.png'), &
            f('edit-copy', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-copy.png'), &
            f('edit-copy', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-copy.png'), &
            f('edit-paste', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-paste.png'), &
            f('edit-paste', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-paste.png'), &
            f('edit-paste', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-paste.png'), &
            f('edit-paste', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-paste.png'), &
            f('edit-paste', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-paste.png'), &
            f('document-open', 16, 'actions/16', 'Icons/Chicago95/actions/16/document-open.png'), &
            f('document-open', 22, 'actions/22', 'Icons/Chicago95/actions/22/document-open.png'), &
            f('document-open', 24, 'actions/24', 'Icons/Chicago95/actions/24/document-open.png'), &
            f('document-open', 32, 'actions/32', 'Icons/Chicago95/actions/32/document-open.png'), &
            f('document-open', 48, 'actions/48', 'Icons/Chicago95/places/48/folder-drag-accept.png'), &
            f('insert-image', 16, 'actions/16', 'Icons/Chicago95/actions/16/insert-image.png'), &
            f('insert-image', 22, 'actions/22', 'Icons/Chicago95/actions/22/insert-image.png'), &
            f('insert-image', 24, 'actions/24', 'Icons/Chicago95/actions/24/insert-image.png'), &
            f('insert-image', 32, 'actions/32', 'Icons/Chicago95/actions/32/insert-image.png'), &
            f('insert-image', 48, 'actions/48', 'Icons/Chicago95/actions/48/insert-image.png'), &
            f('dialog-ok', 16, 'actions/16', 'Icons/Chicago95/actions/16/gtk-ok.png'), &
            f('dialog-ok', 22, 'actions/22', 'Icons/Chicago95/actions/22/dialog-apply.png'), &
            f('dialog-ok', 24, 'actions/24', 'Icons/Chicago95/actions/24/dialog-apply.png'), &
            f('dialog-ok', 48, 'actions/48', 'Icons/Chicago95/actions/48/dialog-ok-apply.png'), &
            f('dialog-cancel', 16, 'actions/16', 'Icons/Chicago95/actions/16/stock_no.png'), &
            f('dialog-cancel', 22, 'actions/22', 'Icons/Chicago95/actions/22/stock_no.png'), &
            f('dialog-cancel', 24, 'actions/24', 'Icons/Chicago95/actions/24/stock_no.png'), &
            f('zoom-fit-best', 16, 'actions/16', 'Icons/Chicago95/actions/16/zoom-fit-best.png'), &
            f('zoom-fit-best', 22, 'actions/22', 'Icons/Chicago95/actions/22/zoom-fit-best.png'), &
            f('zoom-fit-best', 24, 'actions/24', 'Icons/Chicago95/actions/24/zoom-fit-best.png'), &
            f('zoom-fit-best', 32, 'actions/32', 'Icons/Chicago95/actions/32/zoom-fit-best.png'), &
            f('zoom-fit-best', 48, 'actions/48', 'Icons/Chicago95/actions/48/zoom-fit-best.png'), &
            f('zoom-original', 16, 'actions/16', 'Icons/Chicago95/actions/16/zoom-original.png'), &
            f('zoom-original', 22, 'actions/22', 'Icons/Chicago95/actions/22/zoom-original.png'), &
            f('zoom-original', 24, 'actions/24', 'Icons/Chicago95/actions/24/zoom-original.png'), &
            f('zoom-original', 32, 'actions/32', 'Icons/Chicago95/actions/32/zoom-original.png'), &
            f('zoom-original', 48, 'actions/48', 'Icons/Chicago95/actions/48/zoom-original.png'), &
            f('document-print', 16, 'actions/16', 'Icons/Chicago95/actions/16/document-print.png'), &
            f('document-print', 22, 'actions/22', 'Icons/Chicago95/actions/22/document-print.png'), &
            f('document-print', 24, 'actions/24', 'Icons/Chicago95/actions/24/document-print.png'), &
            f('document-print', 32, 'actions/32', 'Icons/Chicago95/actions/32/document-print.png'), &
            f('document-print', 48, 'actions/48', 'Icons/Chicago95/actions/48/document-print.png'), &
            f('object-rotate-left', 16, 'actions/16', 'Icons/Chicago95/actions/16/object-rotate-left.png'), &
            f('object-rotate-left', 22, 'actions/22', 'Icons/Chicago95/actions/22/object-rotate-left.png'), &
            f('object-rotate-left', 24, 'actions/24', 'Icons/Chicago95/actions/24/object-rotate-left.png'), &
            f('object-rotate-left', 32, 'actions/32', 'Icons/Chicago95/actions/32/object-rotate-left.png'), &
            f('object-rotate-left', 48, 'actions/48', 'Icons/Chicago95/actions/48/object-rotate-left.png'), &
            f('object-rotate-right', 16, 'actions/16', 'Icons/Chicago95/actions/16/object-rotate-right.png'), &
            f('object-rotate-right', 22, 'actions/22', 'Icons/Chicago95/actions/22/object-rotate-right.png'), &
            f('object-rotate-right', 24, 'actions/24', 'Icons/Chicago95/actions/24/object-rotate-right.png'), &
            f('object-rotate-right', 32, 'actions/32', 'Icons/Chicago95/actions/32/object-rotate-right.png'), &
            f('object-rotate-right', 48, 'actions/48', 'Icons/Chicago95/actions/48/object-rotate-right.png'), &
            f('object-flip-horizontal', 16, 'actions/16', 'Icons/Chicago95/actions/16/object-flip-horizontal.png'), &
            f('object-flip-horizontal', 22, 'actions/22', 'Icons/Chicago95/actions/22/object-flip-horizontal.png'), &
            f('object-flip-horizontal', 24, 'actions/24', 'Icons/Chicago95/actions/24/object-flip-horizontal.png'), &
            f('object-flip-horizontal', 32, 'actions/32', 'Icons/Chicago95/actions/32/object-flip-horizontal.png'), &
            f('object-flip-horizontal', 48, 'actions/48', 'Icons/Chicago95/actions/48/object-flip-horizontal.png'), &
            f('object-flip-vertical', 16, 'actions/16', 'Icons/Chicago95/actions/16/object-flip-vertical.png'), &
            f('object-flip-vertical', 22, 'actions/22', 'Icons/Chicago95/actions/22/object-flip-vertical.png'), &
            f('object-flip-vertical', 24, 'actions/24', 'Icons/Chicago95/actions/24/object-flip-vertical.png'), &
            f('object-flip-vertical', 32, 'actions/32', 'Icons/Chicago95/actions/32/object-flip-vertical.png'), &
            f('object-flip-vertical', 48, 'actions/48', 'Icons/Chicago95/actions/48/object-flip-vertical.png'), &
            f('edit-select-all', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-select-all.png'), &
            f('edit-select-all', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-select-all.png'), &
            f('edit-select-all', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-select-all.png'), &
            f('edit-select-all', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-select-all.png'), &
            f('edit-select-all', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-select-all.png'), &
            f('go-top', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-top.png'), &
            f('go-top', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-top.png'), &
            f('go-top', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-top.png'), &
            f('go-top', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-top.png'), &
            f('go-top', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-top.png'), &
            f('go-bottom', 16, 'actions/16', 'Icons/Chicago95/actions/16/go-bottom.png'), &
            f('go-bottom', 22, 'actions/22', 'Icons/Chicago95/actions/22/go-bottom.png'), &
            f('go-bottom', 24, 'actions/24', 'Icons/Chicago95/actions/24/go-bottom.png'), &
            f('go-bottom', 32, 'actions/32', 'Icons/Chicago95/actions/32/go-bottom.png'), &
            f('go-bottom', 48, 'actions/48', 'Icons/Chicago95/actions/48/go-bottom.png'), &
            f('media-playback-start', 16, 'actions/16', 'Icons/Chicago95/actions/16/media-playback-start.png'), &
            f('media-playback-start', 22, 'actions/22', 'Icons/Chicago95/actions/22/media-playback-start.png'), &
            f('media-playback-start', 24, 'actions/24', 'Icons/Chicago95/actions/24/media-playback-start.png'), &
            f('media-playback-start', 32, 'actions/32', 'Icons/Chicago95/actions/32/media-playback-start.png'), &
            f('media-playback-start', 48, 'actions/48', 'Icons/Chicago95/actions/48/media-playback-start.png'), &
            f('image-crop', 16, 'actions/16', 'Icons/Chicago95/actions/16/image-crop.png'), &
            f('image-crop', 24, 'actions/24', 'Icons/Chicago95/actions/24/image-crop.png'), &
            f('object-straighten', 24, 'actions/24', 'Icons/Chicago95/actions/24/object-straighten.png'), &
            f('help-about', 16, 'actions/16', 'Icons/Chicago95/actions/16/help-about.png'), &
            f('help-about', 22, 'actions/22', 'Icons/Chicago95/actions/22/help-about.png'), &
            f('help-about', 24, 'actions/24', 'Icons/Chicago95/actions/24/help-about.png'), &
            f('help-about', 32, 'actions/32', 'Icons/Chicago95/actions/32/help-about.png'), &
            f('help-about', 48, 'actions/48', 'Icons/Chicago95/actions/48/help-about.png'), &
            f('edit-clear', 16, 'actions/16', 'Icons/Chicago95/actions/16/edit-clear.png'), &
            f('edit-clear', 22, 'actions/22', 'Icons/Chicago95/actions/22/edit-clear.png'), &
            f('edit-clear', 24, 'actions/24', 'Icons/Chicago95/actions/24/edit-clear.png'), &
            f('edit-clear', 32, 'actions/32', 'Icons/Chicago95/actions/32/edit-clear.png'), &
            f('edit-clear', 48, 'actions/48', 'Icons/Chicago95/actions/48/edit-clear.png'), &
            f('utilities-terminal', 16, 'apps/16', 'Icons/Chicago95/apps/16/utilities-terminal.png'), &
            f('utilities-terminal', 22, 'apps/22', 'Icons/Chicago95/apps/22/utilities-terminal.png'), &
            f('utilities-terminal', 24, 'apps/24', 'Icons/Chicago95/apps/24/utilities-terminal.png'), &
            f('utilities-terminal', 32, 'apps/32', 'Icons/Chicago95/apps/32/utilities-terminal.png'), &
            f('utilities-terminal', 48, 'apps/48', 'Icons/Chicago95/apps/48/utilities-terminal.png'), &
            f('accessories-text-editor', 16, 'apps/16', 'Icons/Chicago95/apps/16/accessories-text-editor.png'), &
            f('accessories-text-editor', 22, 'apps/22', 'Icons/Chicago95/apps/22/accessories-text-editor.png'), &
            f('accessories-text-editor', 24, 'apps/24', 'Icons/Chicago95/apps/24/accessories-text-editor.png'), &
            f('accessories-text-editor', 32, 'apps/32', 'Icons/Chicago95/apps/32/accessories-text-editor.png'), &
            f('accessories-text-editor', 48, 'apps/48', 'Icons/Chicago95/apps/48/accessories-text-editor.png'), &
            f('x-office-document', 16, 'apps/16', 'Icons/Chicago95/mimes/16/libreoffice-text.png'), &
            f('x-office-document', 22, 'apps/22', 'Icons/Chicago95/mimes/22/x-office-document.png'), &
            f('x-office-document', 24, 'apps/24', 'Icons/Chicago95/mimes/24/x-office-document.png'), &
            f('x-office-document', 32, 'apps/32', 'Icons/Chicago95/mimes/32/x-office-document.png'), &
            f('x-office-document', 48, 'apps/48', 'Icons/Chicago95/mimes/48/libreoffice-text.png'), &
            f('x-office-spreadsheet', 16, 'apps/16', 'Icons/Chicago95/mimes/16/x-office-spreadsheet.png'), &
            f('x-office-spreadsheet', 22, 'apps/22', 'Icons/Chicago95/mimes/22/x-office-spreadsheet.png'), &
            f('x-office-spreadsheet', 24, 'apps/24', 'Icons/Chicago95/mimes/24/x-office-spreadsheet.png'), &
            f('x-office-spreadsheet', 32, 'apps/32', 'Icons/Chicago95/mimes/32/x-office-spreadsheet.png'), &
            f('x-office-spreadsheet', 48, 'apps/48', 'Icons/Chicago95/mimes/48/x-office-spreadsheet.png'), &
            f('x-office-presentation', 16, 'apps/16', 'Icons/Chicago95/mimes/16/libreoffice-presentation.png'), &
            f('x-office-presentation', 22, 'apps/22', 'Icons/Chicago95/mimes/22/x-office-presentation.png'), &
            f('x-office-presentation', 24, 'apps/24', 'Icons/Chicago95/mimes/24/x-office-presentation.png'), &
            f('x-office-presentation', 32, 'apps/32', 'Icons/Chicago95/mimes/32/x-office-presentation.png'), &
            f('x-office-presentation', 48, 'apps/48', 'Icons/Chicago95/mimes/48/libreoffice-presentation.png')]
    end function chicago95

    function f(name, size, folder, path) result(file)
        character(*), intent(in) :: name, folder, path
        integer, intent(in) :: size
        type(icon_file_t) :: file
        file%name = name
        file%size = size
        file%folder = folder
        file%path = path
    end function f

end module fortui_icon_sets
