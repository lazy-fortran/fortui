"""The controls of example/tui_demo.f90 from Python: python3 demo.py [backend]."""

import sys

import fortui as ui

value, checked, name = 25, False, ""
with ui.app(sys.argv[1] if len(sys.argv) > 1 else "auto", 80, 24, "FortUI from Python"):
    while not ui.should_close():
        with ui.frame():
            if ui.key_pressed(ui.KEY_ESCAPE) or ui.shortcut("ctrl+q", "Quit"):
                ui.request_quit()
            ui.text("FortUI from Python", style=ui.HEADING)
            ui.text("Type a name, then press Enter.", style=ui.CAPTION)
            with ui.row(gap=8):
                if ui.button("one", "One"):
                    value = 10
                if ui.button("two", "Two"):
                    value = 90
                if ui.button("quit", "Quit"):
                    ui.request_quit()
            ui.text(f"Value {value}")
            _, value = ui.slider("value", 0, 100, value, step=5, width=240)
            _, checked = ui.checkbox("check", checked, "Enabled")
            _, name, _ = ui.text_input("name", name, "Name", width=240)
print(f"value {value}, enabled {checked}, name {name!r}")
