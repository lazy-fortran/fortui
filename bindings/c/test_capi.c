/* The C interface against the headless backend: widgets report through
 * their results and edited values what injected input did. */
#include <fortui.h>
#include <stdio.h>
#include <string.h>

static int fails;

static void check(int ok, const char *what) {
    if (!ok) {
        fails++;
        printf("FAIL %s\n", what);
    }
}

static int clicks, checked, selected = 1, list_flags, input_flags, chosen_tab = 1;
static int tree_selected, tree_open[3] = {0, 0, 0};
static char name[8] = "ab";

static void frame(void) {
    static const char *const items[] = {"one", "two", "three"};
    static const char *const tabs[] = {"Files", "Log"};
    static const char *const tree[] = {"src", "main.f90", "doc"};
    static const int levels[] = {1, 2, 1};
    static const int ends[] = {2, 5}, tones[] = {FORTUI_TONE_ADDED, FORTUI_TONE_REMOVED};
    int first, last;

    fortui_frame_begin();
    fortui_column_begin(-1, "main");
    fortui_text("Title", FORTUI_HEADING, FORTUI_TONE_NORMAL, 0, 0, NULL);
    fortui_text_runs("+a-bc", ends, tones, 2, FORTUI_CODE, 0, 0);
    fortui_row_begin(8, NULL, 0);
    if (fortui_button("save", "Save", FORTUI_NO_KEY, 0, 1, FORTUI_EMPHASIS_PRIMARY)) clicks++;
    fortui_checkbox("check", &checked, "Check", FORTUI_NO_KEY);
    fortui_row_end();
    fortui_tabs("tabs", tabs, 2, &chosen_tab);
    list_flags |= fortui_list_box("list", items, 3, &selected, 200, 100, NULL, NULL, NULL, 0);
    input_flags |= fortui_text_input("name", name, sizeof name, "Name", 200, 1, 1);
    fortui_tree_view("tree", tree, levels, tree_open, 3, &tree_selected, 100);
    fortui_virtual_list_begin("rows", 1000, 20, 100, &first, &last, 0);
    for (int k = first; k <= last; k++) {
        fortui_row_begin(-1, NULL, 20);
        char id[16];
        snprintf(id, sizeof id, "r%d", k);
        fortui_text("row", FORTUI_BODY, FORTUI_TONE_NORMAL, 0, 0, id);
        fortui_row_end();
    }
    fortui_virtual_list_end();
    fortui_column_end();
    fortui_present();
}

static void click(const char *id) {
    float x, y, w, h;
    check(fortui_test_rect(id, &x, &y, &w, &h), id);
    fortui_test_pointer(x + w / 2, y + h / 2, 1);
    frame();
    fortui_test_pointer(x + w / 2, y + h / 2, 0);
    frame();
}

int main(void) {
    char buf[64];
    float x, y, w, h;

    check(fortui_abi_version() == FORTUI_ABI_VERSION, "the library has the header's version");
    check(fortui_init("no-such-backend", 800, 600, "t", NULL) != 0,
          "an unknown backend is an error");
    check(fortui_init("headless", 800, 600, "capi", NULL) == 0, "headless starts");
    frame();
    frame();

    click("main/save");
    check(clicks == 1, "a click on the button activates it once");
    click("main/check");
    check(checked == 1, "a click on the checkbox sets the caller's value");

    click("main/list");
    check(selected == 2, "a click in the middle of the list selects the second item");
    fortui_test_key(FORTUI_KEY_DOWN);
    frame();
    check(selected == 3, "Down in the focused list selects the next item");
    check(list_flags & FORTUI_CHANGED, "the list reports the change");
    fortui_test_key(FORTUI_KEY_ENTER);
    frame();
    check(list_flags & FORTUI_SUBMITTED, "Enter activates the item");

    click("main/name");
    fortui_test_key(FORTUI_KEY_END);
    frame();
    fortui_test_text("cd\xc3\xa9\xc3\xa9");
    frame();
    /* "abcd" and two 2-byte characters do not fit 7 bytes: the second is cut. */
    check(strcmp(name, "abcd\xc3\xa9") == 0, "typing edits the caller's buffer within its capacity");
    check(input_flags & FORTUI_CHANGED, "the field reports the edit");
    fortui_test_key(FORTUI_KEY_ENTER);
    frame();
    check(input_flags & FORTUI_SUBMITTED, "Enter submits the field");

    check(fortui_test_text_of("main/name", buf, sizeof buf) == strlen(name),
          "the node holds the edited text");
    check(fortui_test_text_of("main/name", buf, 3) == strlen(name) && strcmp(buf, "ab") == 0,
          "a short buffer receives the beginning and the full length");
    check(fortui_test_focused(buf, sizeof buf) > 0 && strcmp(buf, "main/name") == 0,
          "the field keeps the focus");

    check(fortui_test_rect("main/rows/r1", &x, &y, &w, &h) &&
          !fortui_test_rect("main/rows/r100", &x, &y, &w, &h),
          "a virtual list composes the rows in view only");
    {
        /* Shortcuts: Escape, and a held j only where repeats are asked for. */
        int esc = 0, once = 0, held = 0;
        fortui_test_key(FORTUI_KEY_ESCAPE);
        fortui_frame_begin();
        esc = fortui_shortcut("Escape", "Cancel", 0);
        fortui_present();
        fortui_test_press(0, 'j', FORTUI_PRESS_REPEAT);
        fortui_frame_begin();
        once = fortui_shortcut("j", NULL, 0);
        fortui_present();
        fortui_test_press(0, 'j', FORTUI_PRESS_REPEAT);
        fortui_frame_begin();
        held = fortui_shortcut("j", "Down", 1);
        fortui_present();
        check(esc, "Escape presses its shortcut");
        check(!once && held, "a held key presses only a shortcut that repeats");
    }

    check(fortui_set_theme("classic") == 0, "the classic theme is known");
    check(fortui_theme_name(buf, sizeof buf) > 0, "the theme has a name");
    check(fortui_set_theme("no-such-theme") != 0, "an unknown theme is an error");

    {
        static const char *const ok[] = {"sh", "-c", "exit 4"};
        static const char *const missing[] = {"fortui-no-such-program"};
        check(fortui_run_external(ok, 3, NULL) == 4, "a program on the terminal returns its code");
        check(fortui_run_external(missing, 1, NULL) == 127, "a missing program returns 127");
    }
    fortui_request_quit();
    check(fortui_should_close(), "a requested quit closes");
    fortui_shutdown();
    if (fails == 0) printf("C interface: all checks passed\n");
    return fails != 0;
}
