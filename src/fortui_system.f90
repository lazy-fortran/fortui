module fortui_system
    !! What the system itself offers a window: its appearance, its file dialog
    !! and on macOS its own controls (src/c). FortOS has none of them yet, so
    !! there each answers as on a system without it.
    use iso_c_binding, only: c_ptr, c_funptr, c_null_ptr, c_char, c_int, c_int64_t, c_long, c_double
    implicit none
    private
    public :: system_appearance, appearance_watch, appkit_present, appkit_event, appkit_pending, appkit_appearance, &
        appkit_text_width, native_open, native_poll, native_result, native_close

#ifndef FORTUI_FORTOS
    interface
        integer(c_int) function system_appearance() bind(C, name="fortui_system_appearance")
            import c_int
        end function
        !! 1 while the system tells of changes of its appearance and calls `wake`
        !! after one; else somebody has to ask now and then.
        integer(c_int) function appearance_watch(wake) bind(C, name="fortui_appearance_watch")
            import c_int, c_funptr
            type(c_funptr), value :: wake
        end function
    end interface

    ! The system's own controls for a frame (src/c/fortui_appkit.c; macOS).
    interface
        integer(c_int) function appkit_present(window, records, n, painted) &
                bind(C, name="fortui_appkit_present")
            import :: c_ptr, c_char, c_long, c_int
            type(c_ptr), value :: window
            character(kind=c_char), intent(in) :: records(*)
            integer(c_long), value :: n
            integer(c_int), value :: painted
        end function appkit_present
        integer(c_int) function appkit_event(kind, id, idcap, value, valcap) &
                bind(C, name="fortui_appkit_event")
            import :: c_char, c_int
            integer(c_int), intent(out) :: kind
            character(kind=c_char), intent(out) :: id(*), value(*)
            integer(c_int), value :: idcap, valcap
        end function appkit_event
        integer(c_int) function appkit_pending() bind(C, name="fortui_appkit_pending")
            import :: c_int
        end function appkit_pending
        subroutine appkit_appearance(mode) bind(C, name="fortui_appkit_appearance")
            import :: c_int
            integer(c_int), value :: mode
        end subroutine appkit_appearance
        real(c_double) function appkit_text_width(s, n, size, style) &
                bind(C, name="fortui_appkit_text_width")
            import :: c_char, c_long, c_double, c_int
            character(kind=c_char), intent(in) :: s(*)
            integer(c_long), value :: n
            real(c_double), value :: size
            integer(c_int), value :: style
        end function appkit_text_width
    end interface

    interface
        type(c_ptr) function native_open(parent, xid, title, folder, extensions, directory, wake) &
                bind(C, name="fortui_file_native_open")
            import c_ptr, c_funptr, c_int64_t, c_char, c_int
            type(c_ptr), value :: parent
            integer(c_int64_t), value :: xid
            character(c_char), intent(in) :: title(*), folder(*), extensions(*)
            integer(c_int), value :: directory
            type(c_funptr), value :: wake
        end function
        integer(c_int) function native_poll(request) bind(C, name="fortui_file_native_poll")
            import c_ptr, c_int
            type(c_ptr), value :: request
        end function
        integer(c_int) function native_result(request, text, capacity) &
                bind(C, name="fortui_file_native_result")
            import c_ptr, c_char, c_int
            type(c_ptr), value :: request
            character(c_char), intent(out) :: text(*)
            integer(c_int), value :: capacity
        end function
        subroutine native_close(request) bind(C, name="fortui_file_native_close")
            import c_ptr
            type(c_ptr), value :: request
        end subroutine
    end interface
#else
contains

    integer(c_int) function system_appearance()
        system_appearance = 0
    end function system_appearance

    integer(c_int) function appearance_watch(wake)
        type(c_funptr), value :: wake
        appearance_watch = 1
    end function appearance_watch

    integer(c_int) function appkit_present(window, records, n, painted)
        type(c_ptr), value :: window
        character(kind=c_char), intent(in) :: records(*)
        integer(c_long), value :: n
        integer(c_int), value :: painted
        appkit_present = 0
    end function appkit_present

    integer(c_int) function appkit_event(kind, id, idcap, value, valcap)
        integer(c_int), intent(out) :: kind
        character(kind=c_char), intent(inout) :: id(*), value(*)
        integer(c_int), value :: idcap, valcap
        kind = 0
        appkit_event = 0
    end function appkit_event

    integer(c_int) function appkit_pending()
        appkit_pending = 0
    end function appkit_pending

    subroutine appkit_appearance(mode)
        integer(c_int), value :: mode
    end subroutine appkit_appearance

    real(c_double) function appkit_text_width(s, n, size, style)
        character(kind=c_char), intent(in) :: s(*)
        integer(c_long), value :: n
        real(c_double), value :: size
        integer(c_int), value :: style
        appkit_text_width = 0
    end function appkit_text_width

    type(c_ptr) function native_open(parent, xid, title, folder, extensions, directory, wake)
        type(c_ptr), value :: parent
        integer(c_int64_t), value :: xid
        character(kind=c_char), intent(in) :: title(*), folder(*), extensions(*)
        integer(c_int), value :: directory
        type(c_funptr), value :: wake
        native_open = c_null_ptr
    end function native_open

    integer(c_int) function native_poll(request)
        type(c_ptr), value :: request
        native_poll = 5      ! as in the browser: fortui shows its own dialog
    end function native_poll

    integer(c_int) function native_result(request, text, capacity)
        type(c_ptr), value :: request
        character(kind=c_char), intent(inout) :: text(*)
        integer(c_int), value :: capacity
        native_result = 0
    end function native_result

    subroutine native_close(request)
        type(c_ptr), value :: request
    end subroutine native_close
#endif
end module fortui_system
