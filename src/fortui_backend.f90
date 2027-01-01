module fortui_backend
    !! Backend interface between the backend-neutral runtime and a platform/renderer.
    !!
    !! An application injects a backend value: `call ui_init(headless_backend_t(), ...)`.
    !! The runtime copies it, then hands it only semantic frame data, the read-only
    !! canvas store (owned layer data keyed by canvas/key with data versions) and the
    !! normalized input snapshot. A backend owns its platform resources (windows,
    !! GPU buffers, fonts), its realization state (`canvas`) and reports text metrics,
    !! so layout never depends on one renderer.
    !!
    !! Idle rule: `present` never blocks. The runtime decides at each present whether
    !! the next frame may wait and passes that decision to the next `poll`; a host
    !! that cannot block (a browser frame callback) treats `wait` as advisory.
    use iso_fortran_env, only: int32, int64
    use iso_c_binding, only: c_funptr, c_null_funptr
    use fortui_files, only: FILE_UNSUPPORTED
    use fortui_frame, only: ui_frame_t
    use fortui_input, only: input_state_t
    use fortui_canvas, only: canvas_store_t, canvas_realizer_t
    use fortui_net_transport, only: net_transport_t
    use fortui_store, only: store_t, store_default_path
    implicit none
    private

    type, public :: ui_backend_caps_t
        !! Capabilities a backend actually implements (false means unsupported).
        logical :: graphical = .false.
        logical :: canvas_layers = .false.
        logical :: proportional_text = .false.
        logical :: event_waiting = .false.
        !! The host calls the application once per frame (ui_run returns at once).
        logical :: host_driven = .false.
        logical :: high_dpi = .false.
        logical :: pointer = .false.
        logical :: text_entry = .false.
        !! Menu bars go into the system's menu bar (macOS) instead of the window.
        logical :: native_menus = .false.
    end type ui_backend_caps_t

    type, public :: ui_window_config_t
        !! Window request from ui_init (logical units; target_fps 0 = unlimited).
        integer :: width = 800
        integer :: height = 600
        character(len=256) :: title = ""
        integer :: target_fps = 60
        logical :: vsync = .true.
        ! Created hidden; ui_set_window_visible shows it.
        logical :: hidden = .false.
    end type ui_window_config_t

    type, public :: ui_backend_stats_t
        !! Work a backend actually performed (evidence for idle/upload behaviour).
        integer :: presents = 0
        integer :: waits = 0
        integer :: vertex_uploads = 0
        integer :: attribute_uploads = 0
        integer :: index_uploads = 0
    end type ui_backend_stats_t

    type, abstract, public :: ui_backend_t
        !! Set by the runtime before `init`.
        type(ui_window_config_t) :: config = ui_window_config_t()
        !! Canvas layers this backend realized (versions and upload counters).
        type(canvas_realizer_t) :: canvas = canvas_realizer_t()
        integer :: presents = 0
        !! The application's window background (ui_set_window_background) in
        !! place of the theme's, when `own_background`.
        logical :: own_background = .false.
        integer(int32) :: background = 0
        integer :: waits = 0
        !! Seconds until a frame is due when the next poll may wait; negative: wait
        !! for input only. Set by the runtime before each present.
        real :: wake_in = -1.0
        !! Values kept between runs (ui_store_get/set) and the parameters of the
        !! address on hosts without one (ui_set_url_param). `keeps_store`:
        !! write them to a file (store_default_path); headless hosts keep them
        !! in memory only.
        type(store_t) :: store
        type(store_t) :: params
        logical :: keeps_store = .true.
    contains
        procedure(backend_name_i), deferred :: name
        procedure(backend_init_i), deferred :: init
        procedure(backend_shutdown_i), deferred :: shutdown
        procedure(backend_poll_i), deferred :: poll
        procedure(backend_present_i), deferred :: present
        procedure(backend_should_close_i), deferred :: should_close
        procedure(backend_metrics_i), deferred :: install_text_metrics
        procedure(backend_caps_i), deferred :: capabilities
        procedure :: present_news => backend_present_news
        procedure :: stats => backend_stats
        procedure :: hand_over => backend_hand_over
        procedure :: describe => backend_describe
        procedure :: clipboard_set => backend_clipboard_set
        procedure :: clipboard_get => backend_clipboard_get
        procedure :: clipboard_set_html => backend_clipboard_set_html
        procedure :: clipboard_html => backend_clipboard_html
        procedure :: set_title => backend_set_title
        procedure :: keep_open => backend_keep_open
        procedure :: waker => backend_waker
        procedure :: suspend => backend_suspend
        procedure :: resume => backend_resume
        procedure :: set_window_size => backend_set_window_size
        procedure :: set_window_visible => backend_set_window_visible
        procedure :: maximize_window => backend_maximize_window
        procedure :: set_fullscreen => backend_set_fullscreen
        procedure :: open_url => backend_open_url
        procedure :: pop_open_file => backend_pop_open_file
        procedure :: offer_file => backend_offer_file
        procedure :: primary_set => backend_primary_set
        procedure :: drag => backend_drag
        procedure :: primary_get => backend_primary_get
        procedure :: file_open => backend_file_open
        procedure :: file_poll => backend_file_poll
        procedure :: file_cancel => backend_file_cancel
        procedure :: network => backend_network
        procedure :: locale => backend_locale
        procedure :: url_param => backend_url_param
        procedure :: set_url_param => backend_set_url_param
        procedure :: location => backend_location
        procedure :: store_get => backend_store_get
        procedure :: store_set => backend_store_set
    end type ui_backend_t

    abstract interface
        function backend_name_i(self) result(name)
            import :: ui_backend_t
            class(ui_backend_t), intent(in) :: self
            character(len=:), allocatable :: name
        end function backend_name_i

        logical function backend_init_i(self)
            !! Create platform resources for `self%config`; false (with a reported
            !! reason) when the host is unavailable. Never falls back to another host.
            import :: ui_backend_t
            class(ui_backend_t), intent(inout) :: self
        end function backend_init_i

        subroutine backend_shutdown_i(self)
            !! Release every platform resource, including realized canvas resources.
            import :: ui_backend_t
            class(ui_backend_t), intent(inout) :: self
        end subroutine backend_shutdown_i

        subroutine backend_poll_i(self, input, wait)
            !! Translate platform events into the normalized input snapshot and update
            !! input%width/height (logical units) and input%scale (device px per unit).
            !! With `wait`, block until at least one event arrives (idle frames).
            import :: ui_backend_t, input_state_t
            class(ui_backend_t), intent(inout) :: self
            type(input_state_t), intent(inout) :: input
            logical, intent(in) :: wait
        end subroutine backend_poll_i

        subroutine backend_present_i(self, frame, store)
            !! Realize one semantic frame without blocking. Layer data is read from
            !! the store and uploaded only when `self%canvas` reports a new version;
            !! resources of released or reassigned store slots are freed.
            import :: ui_backend_t, ui_frame_t, canvas_store_t
            class(ui_backend_t), intent(inout) :: self
            type(ui_frame_t), intent(in) :: frame
            type(canvas_store_t), intent(in), target :: store
        end subroutine backend_present_i

        logical function backend_should_close_i(self)
            !! Host close request (window manager, terminal interrupt).
            import :: ui_backend_t
            class(ui_backend_t), intent(in) :: self
        end function backend_should_close_i

        subroutine backend_metrics_i(self)
            !! Install the text metrics used by layout (fortui_text) for this backend.
            import :: ui_backend_t
            class(ui_backend_t), intent(inout) :: self
        end subroutine backend_metrics_i

        function backend_caps_i(self) result(caps)
            import :: ui_backend_t, ui_backend_caps_t
            class(ui_backend_t), intent(in) :: self
            type(ui_backend_caps_t) :: caps
        end function backend_caps_i
    end interface

contains
    logical function backend_present_news(self, store) result(is_shown)
        !! The last presented frame again, with the images that have changed in
        !! the store since. False: this backend needs the whole frame.
        class(ui_backend_t), intent(inout) :: self
        type(canvas_store_t), intent(in), target :: store
        is_shown = .false.
        if (self%presents < 0 .or. .not. allocated(store%layers)) return
    end function backend_present_news

    logical function backend_file_open(self, request, title, folder, extensions, directory) &
            result(started)
        !! `directory`: choose a folder instead of a file.
        class(ui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
        character(*), intent(in) :: title, folder, extensions
        logical, intent(in) :: directory
        started = .false.
    end function
    subroutine backend_file_poll(self, request, status, path)
        class(ui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
        integer, intent(out) :: status
        character(:), allocatable, intent(out) :: path
        status = FILE_UNSUPPORTED
        path = ""
    end subroutine
    subroutine backend_file_cancel(self, request)
        class(ui_backend_t), intent(inout) :: self
        integer(int64), intent(in) :: request
    end subroutine

    subroutine backend_network(self, transport)
        !! The host's network transport, called once the backend runs; none
        !! (unallocated) leaves requests unsupported.
        class(ui_backend_t), intent(inout) :: self
        class(net_transport_t), allocatable, intent(out) :: transport
        if (self%presents < 0) continue
    end subroutine backend_network

    function backend_locale(self) result(tag)
        !! The user's language as a BCP 47 tag ("zh-CN", "de-AT"), from LC_ALL,
        !! LC_MESSAGES or LANG ("de_AT.UTF-8"); "" when unknown.
        class(ui_backend_t), intent(in) :: self
        character(len=:), allocatable :: tag
        character(len=64) :: v
        integer :: n, st, k
        character(len=11), parameter :: names(3) = [character(len=11) :: 'LC_ALL', 'LC_MESSAGES', 'LANG']
        tag = ""
        if (self%presents < 0) return
        do k = 1, 3
            call get_environment_variable(trim(names(k)), v, n, st)
            if (st /= 0 .or. n == 0) cycle
            if (v(1:n) == 'C' .or. v(1:n) == 'POSIX') cycle
            tag = v(1:n)
            exit
        end do
        k = scan(tag, '.@')
        if (k > 0) tag = tag(1:k - 1)
        k = index(tag, '_')
        if (k > 0) tag(k:k) = '-'
    end function backend_locale

    function backend_url_param(self, name) result(value)
        !! A parameter of the address the application was opened with (the
        !! page's query in a browser); elsewhere the last value set.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: name
        character(len=:), allocatable :: value
        value = self%params%get(name)
    end function backend_url_param

    subroutine backend_set_url_param(self, name, value, push)
        !! Change a parameter of the address ("" removes it); `push` makes it a
        !! step that Back returns from, where there is history.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: name, value
        logical, intent(in) :: push
        if (.not. self%params%loaded) call self%params%use_file('')
        call self%params%set(name, value)
        if (push) continue
    end subroutine backend_set_url_param

    function backend_location(self) result(where)
        !! The address of what is shown: "?name=value&..." where there is no page.
        class(ui_backend_t), intent(inout) :: self
        character(len=:), allocatable :: where
        integer :: k
        where = ''
        do k = 1, self%params%count
            if (len(self%params%values(k)%s) == 0) cycle
            if (len(where) == 0) then
                where = '?'
            else
                where = where // '&'
            end if
            where = where // trim(self%params%keys(k)) // '=' // self%params%values(k)%s
        end do
    end function backend_location

    function backend_store_get(self, key) result(value)
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: key
        character(len=:), allocatable :: value
        call open_store(self)
        value = self%store%get(key)
    end function backend_store_get

    subroutine backend_store_set(self, key, value)
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: key, value
        call open_store(self)
        call self%store%set(key, value)
    end subroutine backend_store_set

    subroutine open_store(self)
        class(ui_backend_t), intent(inout) :: self
        if (self%store%loaded) return
        if (self%keeps_store) then
            call self%store%use_file(store_default_path(trim(self%config%title)))
        else
            call self%store%use_file('')
        end if
    end subroutine open_store

    subroutine backend_hand_over(self)
        !! Called by ui_run when the host drives the frames, after the application
        !! is registered; a host may leave the program's main here for good.
        class(ui_backend_t), intent(inout) :: self
    end subroutine backend_hand_over

    subroutine backend_clipboard_set(self, text)
        !! Put UTF-8 `text` on the system clipboard (hosts without one ignore it).
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text
        if (len(text) < 0 .or. self%presents < 0) continue
    end subroutine backend_clipboard_set

    subroutine backend_clipboard_set_html(self, text, html)
        !! `text` on the clipboard and the same content as HTML; hosts whose
        !! clipboard holds text only keep the text.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text, html
        if (len(html) < 0) continue
        call self%clipboard_set(text)
    end subroutine backend_clipboard_set_html

    subroutine backend_clipboard_html(self, html)
        !! The clipboard's content as HTML ("" when it holds none).
        class(ui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: html
        html = ""
        if (self%presents < 0) continue
    end subroutine backend_clipboard_html

    subroutine backend_clipboard_get(self, text)
        !! The clipboard's text ("" when empty or unknown).
        class(ui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: text
        text = ""
        if (self%presents < 0) continue
    end subroutine backend_clipboard_get

    subroutine backend_keep_open(self)
        !! Withdraw the host's close request (the app asked first and the user
        !! chose to stay); backends without one ignore it.
        class(ui_backend_t), intent(inout) :: self
    end subroutine backend_keep_open

    subroutine backend_set_title(self, title)
        !! The window title.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: title
        if (len(title) < 0 .or. self%presents < 0) continue
    end subroutine backend_set_title

    subroutine backend_set_window_size(self, width, height)
        !! Resize the window to width x height logical units (hosts without
        !! windows ignore it).
        class(ui_backend_t), intent(inout) :: self
        integer, intent(in) :: width, height
        if (width + height < 0 .or. self%presents < 0) continue
    end subroutine backend_set_window_size

    subroutine backend_set_window_visible(self, visible)
        !! Show (and raise) or hide the window.
        class(ui_backend_t), intent(inout) :: self
        logical, intent(in) :: visible
        if (visible .or. self%presents < 0) continue
    end subroutine backend_set_window_visible

    subroutine backend_primary_set(self, text)
        !! The X11 primary selection (what middle-click pastes); hosts without
        !! one ignore it.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: text
        if (len(text) < 0 .or. self%presents < 0) continue
    end subroutine backend_primary_set

    subroutine backend_primary_get(self, text)
        class(ui_backend_t), intent(inout) :: self
        character(len=:), allocatable, intent(out) :: text
        text = ""
        if (self%presents < 0) continue
    end subroutine backend_primary_get

    subroutine backend_offer_file(self, path)
        !! Hands a written file to the person: native files already are where
        !! the application wrote them.
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: path
        if (len(path) < 0 .or. self%presents < 0) continue
    end subroutine backend_offer_file

    subroutine backend_open_url(self, url)
        !! Open `url` with the desktop's handler (the default browser).
        class(ui_backend_t), intent(inout) :: self
        character(*), intent(in) :: url
        if (len(url) < 0 .or. self%presents < 0) continue
    end subroutine backend_open_url

    logical function backend_drag(self, kind, text) result(is_carried)
        !! Whether the host carries this to other windows, and brings it back
        !! as input_drop where this one gets it.
        class(ui_backend_t), intent(inout) :: self
        integer, intent(in) :: kind
        character(*), intent(in) :: text
        is_carried = .false.
        if (kind < 0 .or. len(text) < 0 .or. self%presents < 0) continue
    end function backend_drag

    function backend_pop_open_file(self) result(path)
        !! Next file path handed to the app by the OS (Finder/Dock open), or "".
        class(ui_backend_t), intent(inout) :: self
        character(len=:), allocatable :: path
        path = ""
        if (self%presents < 0) continue
    end function backend_pop_open_file

    subroutine backend_maximize_window(self)
        !! Fill the screen's work area with the window.
        class(ui_backend_t), intent(inout) :: self
        if (self%presents < 0) continue
    end subroutine backend_maximize_window

    subroutine backend_set_fullscreen(self, on)
        !! The window over the whole screen, without frame, or back.
        class(ui_backend_t), intent(inout) :: self
        logical, intent(in) :: on
        if (self%presents < 0 .or. on) continue
    end subroutine backend_set_fullscreen

    function backend_waker(self) result(fn)
        !! A C function that wakes the host's event loop and may be called from
        !! any thread, or a null pointer when the host cannot be woken that way
        !! (the runtime then wakes on a timer).
        class(ui_backend_t), intent(in) :: self
        type(c_funptr) :: fn
        fn = c_null_funptr
        if (self%presents < 0) continue
    end function backend_waker

    subroutine backend_suspend(self)
        !! Hand the terminal to another program (an editor) until resume;
        !! nothing on hosts that do not draw on the terminal.
        class(ui_backend_t), intent(inout) :: self
        if (self%presents < 0) continue
    end subroutine backend_suspend

    logical function backend_resume(self) result(ok)
        !! Take the terminal back after suspend; false when that failed.
        class(ui_backend_t), intent(inout) :: self
        ok = .true.
        if (self%presents < 0) continue
    end function backend_resume

    function backend_stats(self) result(stats)
        class(ui_backend_t), intent(in) :: self
        type(ui_backend_stats_t) :: stats

        stats%presents = self%presents
        stats%waits = self%waits
        stats%vertex_uploads = self%canvas%vertex_uploads
        stats%attribute_uploads = self%canvas%attribute_uploads
        stats%index_uploads = self%canvas%index_uploads
    end function backend_stats

    function backend_describe(self) result(text)
        !! Human-readable realization choices (backends override; default: name).
        class(ui_backend_t), intent(in) :: self
        character(len=:), allocatable :: text
        text = self%name()
    end function backend_describe

end module fortui_backend
