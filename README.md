# FortUI

<a href="https://fortran-lang.org/"><img src="https://raw.githubusercontent.com/fortran-lang/assets/cc6fafc67918ea2daef46b965dcec67ed19ef585/powered_by_fortran/wide/powered_by_Fortran_wide.svg" alt="Powered by Fortran" width="240"></a>

A user interface framework written in Fortran. One application code runs as a
desktop window (Vulkan on X11), in a terminal (with images over kitty or
sixel), in the browser (DOM controls through WebAssembly) and headless for
tests and AI agents. Python, C and other languages use it through its C
interface. FortUI is an experimental pre-1.0 framework, and its API may still
change.

## Apps built on FortUI

| App | What it is |
|---|---|
| [fortoffice](https://github.com/lazy-fortran/fortoffice) | Office suite for documents, spreadsheets and presentations |
| [forty](https://github.com/lazy-fortran/forty) | Forty, the assistant of these apps, and the `forty` command for agents |
| [fortedit](https://github.com/lazy-fortran/fortedit) | Keyboard-driven source editor with language support and AI agents |
| [fortgit](https://github.com/lazy-fortran/fortgit) | Git in the terminal and on the desktop |
| [fortterm](https://github.com/lazy-fortran/fortterm) | Terminal emulator with kitty and sixel images |
| [fortphoto](https://github.com/lazy-fortran/fortphoto) | Photo printing with an exact preview |
| [fortscan](https://github.com/lazy-fortran/fortscan) | Multi-page document scanner and PDF assembly |
| [fortyard](https://github.com/lazy-fortran/fortyard) | Self-hosted Fortran forge with CI, review and merge queue |

## Fortran

```fortran
use fortui

call ui_init("auto", 900, 640, "Settings", stat=stat)
call ui_run(settings)

contains

subroutine settings()
    call text("Settings", style=UI_TITLE)
    if (button("save", "Save")) call save_document()
    if (slider("volume", 0, 100, volume)) call volume_changed()
end subroutine settings
```

## Python

The `fortui` Python package needs only the standard library (`ctypes`) and
the shared library:

```python
import fortui as ui

with ui.app("auto", 900, 600, "Demo"):
    while not ui.should_close():
        with ui.frame():
            if ui.button("save", "Save"):
                save()
            changed, width = ui.slider("width", 1, 10, width)
```

```sh
make shared                     # build/capi/lib/libfortui.so
FORTUI_LIB=build/capi/lib/libfortui.so PYTHONPATH=bindings/python \
    python3 bindings/python/demo.py
```

C, C++, Go, Julia and Rust use the same interface through
[include/fortui.h](include/fortui.h).

## Build

```sh
fpm build
fpm test
fpm run --example theme_gallery     # the desktop demo
fpm run --example tui_demo          # the terminal demo
```

The desktop backend links no library at build time: it opens libxcb and the
Vulkan loader at run time. [docs/GUIDE.md](docs/GUIDE.md) covers the authoring
API, the browser build, themes, the terminal emulator, images and printing,
file selection, network and programs, and the dependencies and their
licences. [DESIGN.md](DESIGN.md) explains the architecture and
[PLAN.md](PLAN.md) what comes next.

## Licence

FortUI is MIT licensed ([LICENSE](LICENSE)). It ships no fonts or icons and
uses those installed on the system. Microsoft, Windows and Fluent are
trademarks of the Microsoft group of companies, and other names are
trademarks of their owners. FortUI is not affiliated with or endorsed by
them.

AI assistance: this documentation was prepared with AI assistance; project
maintainers retain responsibility for its content and technical decisions.
