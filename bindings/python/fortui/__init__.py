"""FortUI for Python: immediate composition over FortUI's retained runtime.

    import fortui as ui

    with ui.app("auto", 900, 600, "Demo"):
        while not ui.should_close():
            with ui.frame():
                if ui.button("save", "Save"):
                    save()
                changed, width = ui.slider("width", 1, 10, width)

The application keeps its values and passes them in every frame; widgets
that edit a value return whether it changed and the new value. The library
is libfortui.so from FORTUI_LIB, next to this package, or the system search
path. Only the standard library is used.
"""

import contextlib
import ctypes
import ctypes.util
import os
from ctypes import POINTER, c_char_p, c_double, c_float, c_int, c_int32, c_size_t, c_void_p

ABI_VERSION = 2
NO_KEY = -(2**31)
FILL = -1.0
CHANGED, SUBMITTED = 1, 2

BODY, CAPTION, HEADING, TITLE, CODE = 1, 2, 3, 4, 5
(TONE_NORMAL, TONE_POSITIVE, TONE_NEGATIVE, TONE_MUTED, TONE_ACCENT, TONE_KEYWORD,
 TONE_STRING, TONE_COMMENT, TONE_NUMBER, TONE_TYPE, TONE_PREPROC, TONE_ADDED,
 TONE_REMOVED, TONE_HUNK, TONE_LINK, TONE_STRONG, TONE_EMPHASIS, TONE_ATTENTION) = range(18)
EMPHASIS_NORMAL, EMPHASIS_PRIMARY, EMPHASIS_QUIET = 0, 1, 2
(KEY_NONE, KEY_ENTER, KEY_ESCAPE, KEY_TAB, KEY_BACKSPACE, KEY_DELETE, KEY_HOME, KEY_END,
 KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_PAGE_UP, KEY_PAGE_DOWN, KEY_SPACE,
 KEY_INSERT) = range(16)
KEY_F1 = 16
MOD_CTRL, MOD_ALT, MOD_SHIFT, MOD_META = 1, 2, 4, 8
PRESS_REPEAT = 256

_P = c_char_p
_F = c_float
_I = c_int
_PI = POINTER(c_int)
_PF = POINTER(c_float)
_SIGNATURES = {
    "abi_version": (_I, []),
    "init": (_I, [_P, _I, _I, _P, _P]),
    "shutdown": (None, []),
    "frame_begin": (None, []),
    "present": (None, []),
    "should_close": (_I, []),
    "request_quit": (None, []),
    "request_frame": (None, []),
    "wake_after": (None, [c_double]),
    "waker": (c_void_p, []),
    "time": (c_double, []),
    "set_theme": (_I, [_P]),
    "theme_name": (c_size_t, [c_void_p, c_size_t]),
    "window_size": (None, [_PF, _PF]),
    "available": (None, [_PF, _PF]),
    "set_title": (None, [_P]),
    "row_begin": (None, [_F, _P, _F]),
    "row_end": (None, []),
    "column_begin": (None, [_F, _P]),
    "column_end": (None, []),
    "split_begin": (None, [_P, _F, _F, _F]),
    "split_next": (None, []),
    "split_end": (None, []),
    "scroll_begin": (None, [_P, _F, _I]),
    "scroll_end": (None, []),
    "virtual_list_begin": (None, [_P, _I, _F, _F, _PI, _PI, _I]),
    "virtual_list_end": (None, []),
    "modal_begin": (None, [_P, _P, _F, _F]),
    "modal_end": (None, []),
    "group_begin": (None, [_P, _P, _F]),
    "group_end": (None, []),
    "text": (None, [_P, _I, _I, _F, _I, _P]),
    "text_runs": (None, [_P, _PI, _PI, _I, _I, _F, _I]),
    "button": (_I, [_P, _P, c_int32, _F, _I, _I]),
    "checkbox": (_I, [_P, _PI, _P, c_int32]),
    "slider_int": (_I, [_P, _I, _I, _PI, _I, c_int32, _F]),
    "slider_real": (_I, [_P, _F, _F, _PF, _F, c_int32, _F]),
    "tabs": (_I, [_P, c_void_p, _I, _PI]),
    "list_box": (_I, [_P, c_void_p, _I, _PI, _F, _F, _PI, _PI, _PI, _I]),
    "text_input": (_I, [_P, c_void_p, c_size_t, _P, _F, _I, _I]),
    "scroll_text": (None, [_P, _P, _F, _F]),
    "tree_view": (_I, [_P, c_void_p, _PI, _PI, _I, _PI, _F]),
    "menu": (_I, [_P, _P, c_void_p, _I]),
    "dropdown": (_I, [_P, c_void_p, _I, _PI, _F]),
    "badge": (None, [_P, _I]),
    "toast": (None, [_P, _I, _F]),
    "key_pressed": (_I, [_I]),
    "shortcut": (_I, [_P, _P, _I]),
    "focus": (None, [_P, c_int32]),
    "has_focus": (_I, [_P, c_int32]),
    "reveal": (None, [_P, c_int32]),
    "clipboard_set": (None, [_P]),
    "clipboard_text": (c_size_t, [c_void_p, c_size_t]),
    "run_external": (_I, [c_void_p, _I, _P]),
    "test_key": (None, [_I]),
    "test_press": (None, [_I, _I, _I]),
    "test_text": (None, [_P]),
    "test_pointer": (None, [_F, _F, _I]),
    "test_wheel": (None, [_F]),
    "test_rect": (_I, [_P, _PF, _PF, _PF, _PF]),
    "test_text_of": (c_size_t, [_P, c_void_p, c_size_t]),
    "test_focused": (c_size_t, [c_void_p, c_size_t]),
}


def _load():
    path = os.environ.get("FORTUI_LIB")
    if not path:
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "libfortui.so")
        path = here if os.path.exists(here) else ctypes.util.find_library("fortui")
    if not path:
        raise ImportError("libfortui.so not found: set FORTUI_LIB or run bindings/build.sh")
    lib = ctypes.CDLL(path)
    for name, (restype, argtypes) in _SIGNATURES.items():
        fn = getattr(lib, "fortui_" + name)
        fn.restype = restype
        fn.argtypes = argtypes
    if lib.fortui_abi_version() != ABI_VERSION:
        raise ImportError(f"{path} has interface version {lib.fortui_abi_version()}, "
                          f"this package {ABI_VERSION}")
    return lib


_lib = _load()


def _s(value):
    return None if value is None else str(value).encode()


def _strings(values):
    array = (c_char_p * max(len(values), 1))(*[_s(v) for v in values])
    return ctypes.cast(array, c_void_p), array


def _key(key):
    return NO_KEY if key is None else key


def _size(value):
    return 0.0 if value is None else value


def _gap(value):
    return -1.0 if value is None else value


def _string_result(fn, *args):
    n = fn(*args, None, 0)
    buf = ctypes.create_string_buffer(n + 1)
    fn(*args, buf, n + 1)
    return buf.value.decode()


class BackendError(RuntimeError):
    """The requested backend is unknown or unavailable."""


# --- lifecycle ----------------------------------------------------------------------

def init(backend="auto", width=900, height=600, title="FortUI", theme=None):
    if _lib.fortui_init(_s(backend), width, height, _s(title), _s(theme)) != 0:
        raise BackendError(f"backend {backend!r} is unknown or unavailable")


def shutdown():
    _lib.fortui_shutdown()


@contextlib.contextmanager
def app(backend="auto", width=900, height=600, title="FortUI", theme=None):
    """Start a backend and shut it down on leaving, also on an exception,
    so that a terminal is always restored."""
    init(backend, width, height, title, theme)
    try:
        yield
    finally:
        shutdown()


@contextlib.contextmanager
def frame():
    """One frame: its widgets are composed inside the block."""
    _lib.fortui_frame_begin()
    yield
    _lib.fortui_present()


def should_close():
    return bool(_lib.fortui_should_close())


def request_quit():
    _lib.fortui_request_quit()


def request_frame():
    _lib.fortui_request_frame()


def wake_after(seconds):
    _lib.fortui_wake_after(seconds)


def waker():
    """A function that any thread may call to wake the event loop, or None."""
    address = _lib.fortui_waker()
    return ctypes.CFUNCTYPE(None)(address) if address else None


def time():
    return _lib.fortui_time()


def set_theme(name):
    if _lib.fortui_set_theme(_s(name)) != 0:
        raise ValueError(f"unknown theme {name!r}")


def theme_name():
    return _string_result(_lib.fortui_theme_name)


def window_size():
    w, h = c_float(), c_float()
    _lib.fortui_window_size(ctypes.byref(w), ctypes.byref(h))
    return w.value, h.value


def available():
    """(width, height) a filling widget composed next would get."""
    w, h = c_float(), c_float()
    _lib.fortui_available(ctypes.byref(w), ctypes.byref(h))
    return w.value, h.value


def set_title(title):
    _lib.fortui_set_title(_s(title))


# --- layout -------------------------------------------------------------------------

@contextlib.contextmanager
def row(gap=None, id=None, height=None):
    _lib.fortui_row_begin(_gap(gap), _s(id), _size(height))
    yield
    _lib.fortui_row_end()


@contextlib.contextmanager
def column(gap=None, id=None):
    _lib.fortui_column_begin(_gap(gap), _s(id))
    yield
    _lib.fortui_column_end()


class _Split:
    def next(self):
        _lib.fortui_split_next()


@contextlib.contextmanager
def split(id, first=None, last=None, gap=None):
    """Panes side by side, separated by calling next() on the yielded value."""
    _lib.fortui_split_begin(_s(id), _size(first), _size(last), _gap(gap))
    yield _Split()
    _lib.fortui_split_end()


@contextlib.contextmanager
def scroll(id, height, stick=False):
    _lib.fortui_scroll_begin(_s(id), height, int(stick))
    yield
    _lib.fortui_scroll_end()


@contextlib.contextmanager
def virtual_list(id, count, row_height, height, stick=False):
    """Yields the 0-based range of rows to compose; compose each in a row of
    exactly row_height."""
    first, last = c_int(), c_int()
    _lib.fortui_virtual_list_begin(_s(id), count, row_height, height, ctypes.byref(first),
                                   ctypes.byref(last), int(stick))
    yield range(first.value - 1, last.value)
    _lib.fortui_virtual_list_end()


@contextlib.contextmanager
def modal(id, title, width=None, height=None):
    _lib.fortui_modal_begin(_s(id), _s(title), _size(width), _size(height))
    yield
    _lib.fortui_modal_end()


@contextlib.contextmanager
def group(id, title, height=None):
    """A titled frame around what the block composes."""
    _lib.fortui_group_begin(_s(id), _s(title), _size(height))
    yield
    _lib.fortui_group_end()


# --- widgets ------------------------------------------------------------------------

def text(value, style=BODY, tone=TONE_NORMAL, width=None, ellipsis=False, id=None):
    _lib.fortui_text(_s(value), style, tone, _size(width), int(ellipsis), _s(id))


def text_runs(runs, style=BODY, width=None, ellipsis=False):
    """Text of (string, tone) runs, as in one coloured diff or log line."""
    encoded = [s.encode() for s, _ in runs]
    ends, at = [], 0
    for piece in encoded:
        at += len(piece)
        ends.append(at)
    n = len(runs)
    _lib.fortui_text_runs(b"".join(encoded), (c_int * max(n, 1))(*ends),
                          (c_int * max(n, 1))(*[t for _, t in runs]), n, style,
                          _size(width), int(ellipsis))


def button(id, label=None, key=None, width=None, enabled=True, emphasis=EMPHASIS_NORMAL):
    return bool(_lib.fortui_button(_s(id), _s(label), _key(key), _size(width), int(enabled),
                                   emphasis))


def checkbox(id, checked, label=None, key=None):
    v = c_int(int(checked))
    changed = _lib.fortui_checkbox(_s(id), ctypes.byref(v), _s(label), _key(key))
    return bool(changed), bool(v.value)


def slider(id, lo, hi, value, step=None, key=None, width=None):
    """An integer slider for integer bounds, else a real one."""
    if all(isinstance(x, int) for x in (lo, hi, value)):
        v = c_int(value)
        changed = _lib.fortui_slider_int(_s(id), lo, hi, ctypes.byref(v), step or 0, _key(key),
                                         _size(width))
    else:
        v = c_float(value)
        changed = _lib.fortui_slider_real(_s(id), lo, hi, ctypes.byref(v), step or 0.0,
                                          _key(key), _size(width))
    return bool(changed), v.value


def tabs(id, labels, selected):
    """`selected` and the result are 0-based."""
    p, _keep = _strings(labels)
    v = c_int(selected + 1)
    changed = _lib.fortui_tabs(_s(id), p, len(labels), ctypes.byref(v))
    return bool(changed), v.value - 1


def _ints(values):
    return None if values is None else (c_int * max(len(values), 1))(*values)


def list_box(id, items, selected, width=None, height=None, tones=None, lead=None,
             lead_tones=None, style=0):
    """(changed, selected, activated); `selected` 0-based, -1 for none.
    `tones[k]` colours item k, whose first `lead[k]` bytes take `lead_tones[k]`."""
    p, _keep = _strings(items)
    v = c_int(selected + 1)
    flags = _lib.fortui_list_box(_s(id), p, len(items), ctypes.byref(v), _size(width),
                                 _size(height), _ints(tones), _ints(lead), _ints(lead_tones),
                                 style)
    return bool(flags & CHANGED), v.value - 1, bool(flags & SUBMITTED)


def text_input(id, value, placeholder=None, width=None, enabled=True, lines=1, capacity=None):
    """(changed, value, submitted); `capacity` bounds the UTF-8 bytes."""
    encoded = value.encode()
    cap = capacity or max(4096, 2 * len(encoded) + 1)
    buf = ctypes.create_string_buffer(encoded, max(cap, len(encoded) + 1))
    flags = _lib.fortui_text_input(_s(id), buf, len(buf), _s(placeholder), _size(width),
                                   int(enabled), lines)
    return bool(flags & CHANGED), buf.value.decode(), bool(flags & SUBMITTED)


def scroll_text(id, value, width=None, height=None):
    _lib.fortui_scroll_text(_s(id), _s(value), _size(width), _size(height))


def tree_view(id, labels, levels, open, selected, height=None):
    """(changed, selected); `open` is a list of bools changed in place,
    `selected` 0-based, -1 for none."""
    n = len(labels)
    p, _keep = _strings(labels)
    o = (c_int * max(n, 1))(*[int(x) for x in open])
    v = c_int(selected + 1)
    changed = _lib.fortui_tree_view(_s(id), p, (c_int * max(n, 1))(*levels), o, n,
                                    ctypes.byref(v), _size(height))
    open[:] = [bool(x) for x in o[:n]]
    return bool(changed), v.value - 1


def menu(id, label, items):
    """The item chosen in this frame (0-based), else -1; "-" separates."""
    p, _keep = _strings(items)
    return _lib.fortui_menu(_s(id), _s(label), p, len(items)) - 1


def dropdown(id, options, selected, width=None):
    p, _keep = _strings(options)
    v = c_int(selected + 1)
    changed = _lib.fortui_dropdown(_s(id), p, len(options), ctypes.byref(v), _size(width))
    return bool(changed), v.value - 1


def badge(label, tone=TONE_NORMAL):
    _lib.fortui_badge(_s(label), tone)


def toast(message, tone=TONE_NORMAL, seconds=None):
    _lib.fortui_toast(_s(message), tone, seconds or 0.0)


# --- keyboard, focus, clipboard -----------------------------------------------------

def key_pressed(key):
    return bool(_lib.fortui_key_pressed(key))


def shortcut(chord, label=None, repeat=False):
    return bool(_lib.fortui_shortcut(_s(chord), _s(label), int(bool(repeat))))


def focus(id, key=None):
    _lib.fortui_focus(_s(id), _key(key))


def has_focus(id, key=None):
    return bool(_lib.fortui_has_focus(_s(id), _key(key)))


def reveal(id, key=None):
    _lib.fortui_reveal(_s(id), _key(key))


def clipboard_set(value):
    _lib.fortui_clipboard_set(_s(value))


def clipboard_text():
    return _string_result(_lib.fortui_clipboard_text)


def run_external(args, cwd=None):
    """Run a program on the terminal and wait (an editor): the terminal is
    handed over meanwhile. Its exit code, 127 when it could not start."""
    p, _keep = _strings(args)
    return _lib.fortui_run_external(p, len(args), _s(cwd))


class testing:
    """Input for the next frame and the nodes of the last one (headless)."""

    @staticmethod
    def key(key):
        _lib.fortui_test_key(key)

    @staticmethod
    def press(char, mods=0, repeat=False):
        _lib.fortui_test_press(KEY_NONE, ord(char), mods | (PRESS_REPEAT if repeat else 0))

    @staticmethod
    def text(utf8):
        _lib.fortui_test_text(_s(utf8))

    @staticmethod
    def pointer(x, y, down):
        _lib.fortui_test_pointer(x, y, int(down))

    @staticmethod
    def wheel(steps):
        _lib.fortui_test_wheel(steps)

    @staticmethod
    def rect(id):
        """(x, y, width, height) of the node `id`, or None."""
        v = [c_float() for _ in range(4)]
        if not _lib.fortui_test_rect(_s(id), *[ctypes.byref(x) for x in v]):
            return None
        return tuple(x.value for x in v)

    @staticmethod
    def text_of(id):
        return _string_result(_lib.fortui_test_text_of, _s(id))

    @staticmethod
    def focused():
        return _string_result(_lib.fortui_test_focused)
