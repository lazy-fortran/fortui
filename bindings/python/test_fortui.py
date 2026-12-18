"""The Python package against the headless backend."""

import threading
import unittest

import fortui as ui


class Headless(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ui.init("headless", 800, 600, "python")

    @classmethod
    def tearDownClass(cls):
        ui.shutdown()

    def setUp(self):
        self.clicks = 0
        self.checked = False
        self.level = 3
        self.name = "ab"
        self.submitted = False
        self.item = 0
        self.open = [False, False, False]
        self.rows = range(0)
        self.frame()

    def frame(self):
        with ui.frame():
            with ui.column(id="main"):
                ui.text("Title", style=ui.HEADING)
                ui.text_runs([("+ added", ui.TONE_ADDED), (" - removed", ui.TONE_REMOVED)],
                             style=ui.CODE)
                with ui.row(gap=8):
                    if ui.button("save", "Save", emphasis=ui.EMPHASIS_PRIMARY):
                        self.clicks += 1
                    _, self.checked = ui.checkbox("check", self.checked, "Check")
                _, self.level = ui.slider("level", 0, 10, self.level, width=200)
                changed, self.name, submitted = ui.text_input("name", self.name, "Name",
                                                              width=200)
                self.submitted |= submitted
                _, self.item, _ = ui.list_box("list", ["one", "two", "three"], self.item,
                                              width=200, height=100,
                                              tones=[ui.TONE_NORMAL, ui.TONE_MUTED, ui.TONE_ADDED],
                                              lead=[1, 0, 0], lead_tones=[ui.TONE_ACCENT, 0, 0])
                with ui.group("box", "Box", height=60):
                    ui.text("inside", id="inside")
                ui.tree_view("tree", ["src", "main.f90", "doc"], [1, 2, 1], self.open, -1,
                             height=80)
                with ui.virtual_list("rows", 10000, 20, 100) as rows:
                    self.rows = rows
                    for k in rows:
                        with ui.row(height=20):
                            ui.text(f"row {k}", id=f"r{k + 1}")

    def click(self, id, dx=None):
        x, y, w, h = ui.testing.rect(id)
        at = (x + (w / 2 if dx is None else dx), y + h / 2)
        ui.testing.pointer(*at, True)
        self.frame()
        ui.testing.pointer(*at, False)
        self.frame()

    def test_button_click(self):
        self.click("main/save")
        self.assertEqual(self.clicks, 1)

    def test_checkbox_sets_value(self):
        self.click("main/check")
        self.assertTrue(self.checked)

    def test_slider_keys(self):
        self.click("main/level", dx=1)
        self.assertEqual(self.level, 0)
        ui.testing.key(ui.KEY_RIGHT)
        self.frame()
        self.assertEqual(self.level, 1)

    def test_text_input_unicode(self):
        self.click("main/name")
        ui.testing.key(ui.KEY_END)
        self.frame()
        ui.testing.text("çé€")
        self.frame()
        self.assertEqual(self.name, "abçé€")
        self.assertEqual(ui.testing.text_of("main/name"), "abçé€")
        ui.testing.key(ui.KEY_ENTER)
        self.frame()
        self.assertTrue(self.submitted)

    def test_list_keys(self):
        self.click("main/list")
        with ui.frame():
            self.assertTrue(ui.has_focus("list"))
            self.assertFalse(ui.has_focus("name"))
        start = self.item
        ui.testing.key(ui.KEY_DOWN)
        self.frame()
        self.assertEqual(self.item, start + 1)

    def test_virtual_list_composes_a_screenful(self):
        self.assertEqual(self.rows.start, 0)
        self.assertLess(len(self.rows), 20)
        self.assertIsNotNone(ui.testing.rect("main/rows/r1"))
        self.assertIsNone(ui.testing.rect("main/rows/r100"))

    def test_shortcut_with_modifier(self):
        pressed = []
        ui.testing.press("k", ui.MOD_CTRL)
        with ui.frame():
            pressed.append(ui.shortcut("ctrl+k"))
            pressed.append(ui.shortcut("j"))
        self.assertEqual(pressed, [True, False])

    def test_group_holds_its_content(self):
        box = ui.testing.rect("main/box")
        inside = ui.testing.rect("main/box/inside")
        self.assertIsNotNone(box)
        self.assertTrue(box[1] < inside[1] < box[1] + box[3])

    def test_themes(self):
        ui.set_theme("classic")
        self.assertEqual(ui.theme_name(), "classic")
        with self.assertRaises(ValueError):
            ui.set_theme("no-such-theme")

    def test_waker_callable_from_thread(self):
        wake = ui.waker()
        if wake is not None:
            t = threading.Thread(target=wake)
            t.start()
            t.join()

    def test_run_external(self):
        self.assertEqual(ui.run_external(["sh", "-c", "exit 5"]), 5)
        self.assertEqual(ui.run_external(["pwd"], cwd="/"), 0)

    def test_unknown_backend(self):
        with self.assertRaises(ui.BackendError):
            ui.init("no-such-backend")


if __name__ == "__main__":
    unittest.main()
