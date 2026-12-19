/* FortUI C interface: immediate composition over FortUI's retained runtime.
 *
 * A program composes its whole interface in every frame:
 *
 *     if (fortui_init("auto", 900, 600, "Demo", NULL) != 0) return 1;
 *     while (!fortui_should_close()) {
 *         fortui_frame_begin();
 *         fortui_text("Hello", FORTUI_HEADING, FORTUI_TONE_NORMAL, 0, 0, NULL);
 *         if (fortui_button("save", "Save", FORTUI_NO_KEY, 0, 1, 0)) save();
 *         fortui_present();
 *     }
 *     fortui_shutdown();
 *
 * Strings are NUL-terminated UTF-8, borrowed only during the call; NULL is
 * an absent optional string. Functions returning size_t write a string into
 * buf of cap bytes (NUL-terminated, cut at a character boundary) and return
 * its full length, as snprintf does. Values that a widget edits are passed by
 * pointer and changed in place. A width or height of 0 is the default,
 * FORTUI_FILL fills the remaining space; a negative gap is the default.
 * Identity is the id, scoped by enclosing containers with an id, plus a key
 * in loops (FORTUI_NO_KEY: none). All calls belong to one thread; only the
 * function returned by fortui_waker may be called from others. */
#ifndef FORTUI_H
#define FORTUI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define FORTUI_ABI_VERSION 2

#define FORTUI_NO_KEY INT32_MIN
#define FORTUI_FILL (-1.0f)

/* Bits of widget results. */
#define FORTUI_CHANGED 1
#define FORTUI_SUBMITTED 2

/* Text styles. */
enum {
    FORTUI_BODY = 1, FORTUI_CAPTION = 2, FORTUI_HEADING = 3, FORTUI_TITLE = 4,
    FORTUI_CODE = 5
};

/* Text tones; backends choose the colours. */
enum {
    FORTUI_TONE_NORMAL = 0, FORTUI_TONE_POSITIVE = 1, FORTUI_TONE_NEGATIVE = 2,
    FORTUI_TONE_MUTED = 3, FORTUI_TONE_ACCENT = 4, FORTUI_TONE_KEYWORD = 5,
    FORTUI_TONE_STRING = 6, FORTUI_TONE_COMMENT = 7, FORTUI_TONE_NUMBER = 8,
    FORTUI_TONE_TYPE = 9, FORTUI_TONE_PREPROC = 10, FORTUI_TONE_ADDED = 11,
    FORTUI_TONE_REMOVED = 12, FORTUI_TONE_HUNK = 13, FORTUI_TONE_LINK = 14,
    FORTUI_TONE_STRONG = 15, FORTUI_TONE_EMPHASIS = 16, FORTUI_TONE_ATTENTION = 17
};

/* Button emphasis. */
enum { FORTUI_EMPHASIS_NORMAL = 0, FORTUI_EMPHASIS_PRIMARY = 1, FORTUI_EMPHASIS_QUIET = 2 };

/* Named keys. */
enum {
    FORTUI_KEY_NONE = 0, FORTUI_KEY_ENTER = 1, FORTUI_KEY_ESCAPE = 2, FORTUI_KEY_TAB = 3,
    FORTUI_KEY_BACKSPACE = 4, FORTUI_KEY_DELETE = 5, FORTUI_KEY_HOME = 6,
    FORTUI_KEY_END = 7, FORTUI_KEY_LEFT = 8, FORTUI_KEY_RIGHT = 9, FORTUI_KEY_UP = 10,
    FORTUI_KEY_DOWN = 11, FORTUI_KEY_PAGE_UP = 12, FORTUI_KEY_PAGE_DOWN = 13,
    FORTUI_KEY_SPACE = 14, FORTUI_KEY_INSERT = 15, FORTUI_KEY_F1 = 16, FORTUI_KEY_F12 = 27
};

/* Modifier bits. */
enum { FORTUI_MOD_CTRL = 1, FORTUI_MOD_ALT = 2, FORTUI_MOD_SHIFT = 4, FORTUI_MOD_META = 8 };
/* With the modifiers of fortui_test_press: a repeat of a held key. */
#define FORTUI_PRESS_REPEAT 256

/* Lifecycle. backend: "auto", "gui", "tui" or "headless" (NULL: "auto");
 * theme: NULL for the default. 0 on success. */
int fortui_abi_version(void);
int fortui_init(const char *backend, int width, int height, const char *title,
                const char *theme);
void fortui_shutdown(void);
void fortui_frame_begin(void);
void fortui_present(void);
int fortui_should_close(void);
void fortui_request_quit(void);
void fortui_request_frame(void);
void fortui_wake_after(double seconds);
typedef void (*fortui_waker_fn)(void);
fortui_waker_fn fortui_waker(void);
double fortui_time(void);
int fortui_set_theme(const char *name);
size_t fortui_theme_name(char *buf, size_t cap);
void fortui_window_size(float *width, float *height);
/* The space a filling widget composed next would get. */
void fortui_available(float *width, float *height);
void fortui_set_title(const char *title);

/* Layout. Every _begin has its _end in the same frame. */
void fortui_row_begin(float gap, const char *id, float height);
void fortui_row_end(void);
void fortui_column_begin(float gap, const char *id);
void fortui_column_end(void);
void fortui_split_begin(const char *id, float first, float last, float gap);
void fortui_split_next(void);
void fortui_split_end(void);
void fortui_scroll_begin(const char *id, float height, int stick);
void fortui_scroll_end(void);
void fortui_virtual_list_begin(const char *id, int count, float row_height, float height,
                               int *first, int *last, int stick);
void fortui_virtual_list_end(void);
void fortui_modal_begin(const char *id, const char *title, float width, float height);
void fortui_modal_end(void);
/* A titled frame around what follows (height 0: the remaining height). */
void fortui_group_begin(const char *id, const char *title, float height);
void fortui_group_end(void);

/* Widgets. Functions returning int report activation or FORTUI_CHANGED and
 * FORTUI_SUBMITTED bits for the current frame. */
void fortui_text(const char *value, int style, int tone, float width, int ellipsis,
                 const char *id);
void fortui_text_runs(const char *value, const int *ends, const int *tones, int n,
                      int style, float width, int ellipsis);
int fortui_button(const char *id, const char *label, int32_t key, float width,
                  int enabled, int emphasis);
int fortui_checkbox(const char *id, int *checked, const char *label, int32_t key);
int fortui_slider_int(const char *id, int lo, int hi, int *value, int step, int32_t key,
                      float width);
int fortui_slider_real(const char *id, float lo, float hi, float *value, float step,
                       int32_t key, float width);
int fortui_tabs(const char *id, const char *const *labels, int n, int *selected);
/* tones[k] colours item k, whose first lead[k] bytes take lead_tones[k];
 * each array has n elements or is NULL. style 0 is the default, FORTUI_CODE
 * monospaced. */
int fortui_list_box(const char *id, const char *const *items, int n, int *selected,
                    float width, float height, const int *tones, const int *lead,
                    const int *lead_tones, int style);
int fortui_text_input(const char *id, char *buf, size_t cap, const char *placeholder,
                      float width, int enabled, int lines);
void fortui_scroll_text(const char *id, const char *value, float width, float height);
int fortui_tree_view(const char *id, const char *const *labels, const int *levels, int *open,
                     int n, int *selected, float height);
int fortui_menu(const char *id, const char *label, const char *const *items, int n);
int fortui_dropdown(const char *id, const char *const *options, int n, int *selected,
                    float width);
void fortui_badge(const char *label, int tone);
void fortui_toast(const char *message, int tone, float seconds);

/* Keyboard, focus, clipboard. */
int fortui_key_pressed(int key);
/* chord: "j", "?", "Escape", "ctrl+k", "g o"; repeat: also each repeat of a
 * held key; label: the action named in the terminal's key line, or NULL. */
int fortui_shortcut(const char *chord, const char *label, int repeat);
void fortui_focus(const char *id, int32_t key);
int fortui_has_focus(const char *id, int32_t key);
void fortui_reveal(const char *id, int32_t key);
void fortui_clipboard_set(const char *value);
size_t fortui_clipboard_text(char *buf, size_t cap);

/* Run a program on the terminal and wait (an editor, a pager): a terminal
 * backend hands the terminal over meanwhile and redraws after. Its exit
 * code, 127 when it could not start. */
int fortui_run_external(const char *const *args, int n, const char *cwd);

/* Testing with the headless backend: input for the next frame and the
 * nodes of the last one, by their full scoped id. */
void fortui_test_key(int key);
void fortui_test_press(int key, int code, int mods);
void fortui_test_text(const char *utf8);
void fortui_test_pointer(float x, float y, int down);
void fortui_test_wheel(float steps);
int fortui_test_rect(const char *id, float *x, float *y, float *width, float *height);
size_t fortui_test_text_of(const char *id, char *buf, size_t cap);
size_t fortui_test_focused(char *buf, size_t cap);

#ifdef __cplusplus
}
#endif

#endif
