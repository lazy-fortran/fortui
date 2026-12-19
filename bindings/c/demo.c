/* The controls of example/tui_demo.f90 from C: demo [backend]. */
#include <fortui.h>
#include <stdio.h>

int main(int argc, char **argv) {
    int value = 25, checked = 0;
    char name[64] = "", line[32];

    if (fortui_init(argc > 1 ? argv[1] : "auto", 80, 24, "FortUI from C", NULL) != 0) return 1;
    while (!fortui_should_close()) {
        fortui_frame_begin();
        if (fortui_key_pressed(FORTUI_KEY_ESCAPE) || fortui_shortcut("ctrl+q", "Quit", 0))
            fortui_request_quit();
        fortui_text("FortUI from C", FORTUI_HEADING, FORTUI_TONE_NORMAL, 0, 0, NULL);
        fortui_text("Type a name, then press Enter.", FORTUI_CAPTION, FORTUI_TONE_NORMAL, 0, 0,
                    NULL);
        fortui_row_begin(8, NULL, 0);
        if (fortui_button("one", "One", FORTUI_NO_KEY, 0, 1, 0)) value = 10;
        if (fortui_button("two", "Two", FORTUI_NO_KEY, 0, 1, 0)) value = 90;
        if (fortui_button("quit", "Quit", FORTUI_NO_KEY, 0, 1, 0)) fortui_request_quit();
        fortui_row_end();
        snprintf(line, sizeof line, "Value %d", value);
        fortui_text(line, FORTUI_BODY, FORTUI_TONE_NORMAL, 0, 0, NULL);
        fortui_slider_int("value", 0, 100, &value, 5, FORTUI_NO_KEY, 240);
        fortui_checkbox("check", &checked, "Enabled", FORTUI_NO_KEY);
        fortui_text_input("name", name, sizeof name, "Name", 240, 1, 1);
        fortui_present();
    }
    fortui_shutdown();
    printf("value %d, enabled %d, name \"%s\"\n", value, checked, name);
    return 0;
}
