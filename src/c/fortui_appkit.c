/*
 * fortui_appkit.c - a frame realized as native AppKit views (macOS).
 *
 * The desktop backend hands over the frame as the records of
 * fortui_records (the browser host reads the same) together with the window
 * fortwin opened. Controls become AppKit views in a flipped root view over
 * the window's content, created and updated by id and removed when a frame
 * no longer has them: labels, buttons, check boxes, fields, lists (tables),
 * text views, titled groups (Liquid Glass cards), dialogs and notifications
 * (glass panels). AppKit draws and composites them on the GPU; macOS 26
 * gives them Liquid Glass. What they report (activated, focused, edited,
 * submitted, a row chosen) is queued as the host events of fortui_input.
 *
 * Plain C over the Objective-C runtime, like fortwin: nothing to link and no
 * Objective-C compiler. Only the view factories are AppKit; the records,
 * the registry and the events would serve UIKit alike.
 */
#ifdef __APPLE__
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void *id;
typedef void *SEL;
typedef struct { double x, y; } pt_t;
typedef struct { double w, h; } sz_t;
typedef struct { pt_t o; sz_t s; } rc_t;
typedef struct { id receiver; id super_class; } super_t;
typedef struct { unsigned long location, length; } range_t;

static id (*cls_)(const char *);
static SEL (*sel_)(const char *);
static void *msg, *msg_super;
#define C(n) cls_(n)
#define S(n) sel_(n)
#define O0(o, s) ((id(*)(id, SEL))msg)(o, S(s))
#define O1(o, s, a) ((id(*)(id, SEL, id))msg)(o, S(s), a)
#define V0(o, s) ((void(*)(id, SEL))msg)(o, S(s))
#define V1(o, s, a) ((void(*)(id, SEL, id))msg)(o, S(s), a)
#define VB(o, s, a) ((void(*)(id, SEL, signed char))msg)(o, S(s), (signed char)(a))
#define VL(o, s, a) ((void(*)(id, SEL, long))msg)(o, S(s), (long)(a))
#define VD(o, s, a) ((void(*)(id, SEL, double))msg)(o, S(s), (double)(a))
#define VR(o, s, r) ((void(*)(id, SEL, rc_t))msg)(o, S(s), r)
#define B0(o, s) ((signed char(*)(id, SEL))msg)(o, S(s))
#define B1(o, s, a) ((signed char(*)(id, SEL, id))msg)(o, S(s), a)
#define L0(o, s) ((long(*)(id, SEL))msg)(o, S(s))

enum { HOST_ACTIVATE = 1, HOST_FOCUS = 2, HOST_BLUR = 3, HOST_VALUE = 4, HOST_SUBMIT = 5,
       HOST_DISMISS = 6 };
enum { UI_TEXT = 1, UI_BUTTON = 2, UI_SLIDER = 3, UI_CHECKBOX = 4, UI_TAB = 5, UI_SCROLL_TEXT = 7,
       UI_TEXT_INPUT = 8, UI_LINK = 9, UI_TEXT_AREA = 10, UI_LIST_BOX = 11, UI_ICON = 13,
       UI_SELECT = 14, UI_MENU_ITEM = 15, UI_SEPARATOR = 16, UI_GROUP = 17 };
/* Entries of controls made of several nodes: a row of tabs, an open menu. */
enum { KIND_TABS = -3, KIND_MENU = -4 };
enum { KIND_DIALOG = 5, KIND_POPUP = 7, KIND_TOASTS = 8 };
enum { F_DISABLED = 2, F_FOCUSED = 8, F_CHECKED = 32, F_ELLIPSIS = 64, F_SECRET = 4096 };
enum { STYLE_CAPTION = 2, STYLE_HEADING = 3, STYLE_TITLE = 4, STYLE_CODE = 5 };

static int setup(void);
static id str(const char *s);

/* --- the events the frame takes ---------------------------------------------------------- */

typedef struct { int kind; char *id, *value; } event_t;
static event_t events[64];
static int ev_head, ev_tail;

static void post(int kind, const char *ident, const char *value) {
    int next = (ev_tail + 1) % 64;
    if (!ident) return;
    /* A value still queued for the same control is replaced: typing faster
     * than frames must leave the latest text, not the first ones. */
    if (kind == HOST_VALUE)
        for (int k = ev_head; k != ev_tail; k = (k + 1) % 64)
            if (events[k].kind == HOST_VALUE && strcmp(events[k].id, ident) == 0) {
                free(events[k].value);
                events[k].value = strdup(value ? value : "");
                return;
            }
    if (next == ev_head) return;
    events[ev_tail].kind = kind;
    events[ev_tail].id = strdup(ident);
    events[ev_tail].value = strdup(value ? value : "");
    ev_tail = next;
}

int fortui_appkit_pending(void) { return ev_head != ev_tail; }

/* The application's appearance: 0 the system's, 1 light, 2 dark. */
void fortui_appkit_appearance(int mode) {
    static int is_set = -1;
    if (mode == is_set || !setup()) return;
    is_set = mode; /* AppKit lays its title bars out anew each time it is told */
    id app = O0(C("NSApplication"), "sharedApplication");
    const char *name = mode == 1 ? "NSAppearanceNameAqua" : mode == 2 ? "NSAppearanceNameDarkAqua" : NULL;
    V1(app, "setAppearance:", name ? O1(C("NSAppearance"), "appearanceNamed:", str(name)) : NULL);
}

/* The next event: its kind, id and value into the caller's buffers; 0 when none. */
int fortui_appkit_event(int *kind, char *ident, int idcap, char *value, int valcap) {
    if (ev_head == ev_tail) return 0;
    event_t *e = &events[ev_head];
    ev_head = (ev_head + 1) % 64;
    *kind = e->kind;
    snprintf(ident, (size_t)idcap, "%s", e->id);
    snprintf(value, (size_t)valcap, "%s", e->value);
    free(e->id);
    free(e->value);
    return 1;
}

/* --- views by id --------------------------------------------------------------------------- */

typedef struct {
    char *id;
    int kind, seen, rows, flags;
    id view, inner;             /* outermost view; table, text view or field */
    id *items;                  /* a list's rows (NSAttributedString) */
    char *tip, *name;           /* what it says on hover, and to a screen reader */
    char *body, *text, *runs;   /* what was shown, to touch only what changed */
    char *said[8];              /* a field's last values it reported, newest at said[0] */
    char **ids;                 /* the nodes of a row of tabs or of a menu, by segment or item */
    int nids;
    long value, emphasized;     /* the selected row; the row drawn on the accent */
} entry_t;
static entry_t **entries;
static int n_entries, cap_entries;
static id root, overlay, backdrop, target, window_shown;
static int syncing;

static entry_t *entry_of_view(id v) {
    for (int k = 0; k < n_entries; k++)
        if (entries[k]->view == v || entries[k]->inner == v) return entries[k];
    return NULL;
}

static entry_t *entry_named(const char *ident, int kind, int *fresh) {
    for (int k = 0; k < n_entries; k++)
        if (entries[k]->kind == kind && strcmp(entries[k]->id, ident) == 0) {
            *fresh = 0;
            return entries[k];
        }
    if (n_entries == cap_entries) {
        cap_entries = cap_entries ? 2 * cap_entries : 64;
        entries = realloc(entries, (size_t)cap_entries * sizeof *entries);
    }
    /* Entries stay where they are: callers hold them while adding others. */
    entry_t *e = calloc(1, sizeof *e);
    entries[n_entries++] = e;
    e->id = strdup(ident);
    e->kind = kind;
    e->value = -1;
    e->emphasized = -1;
    *fresh = 1;
    return e;
}

static void drop_rows(entry_t *e) {
    for (int k = 0; k < e->rows; k++) V0(e->items[k], "release");
    free(e->items);
    e->items = NULL;
    e->rows = 0;
}

static void drop(entry_t *e) {
    if (e->view) {
        V0(e->view, "removeFromSuperview");
        V0(e->view, "release");
    }
    drop_rows(e);
    free(e->id);
    free(e->tip);
    free(e->name);
    free(e->body);
    free(e->text);
    free(e->runs);
    for (int k = 0; k < 8; k++) free(e->said[k]);
    for (int k = 0; k < e->nids; k++) free(e->ids[k]);
    free(e->ids);
    free(e);
}

/* The application's value for an edited field is the field's own text a
 * frame or more behind (an echo) unless the field never reported it: then
 * it is new text, typed before the field had the focus or set by the
 * application, and goes into the field. */
static int echo(entry_t *e, const char *value) {
    for (int k = 0; k < 8 && e->said[k]; k++)
        if (strcmp(e->said[k], value) == 0) return 1;
    return 0;
}

static int changed(char **cache, const char *now) {
    if (*cache && strcmp(*cache, now) == 0) return 0;
    free(*cache);
    *cache = strdup(now);
    return 1;
}

/* --- AppKit values ------------------------------------------------------------------------- */

static rc_t rect(double x, double y, double w, double h) { return (rc_t){{x, y}, {w, h}}; }
static id str(const char *s) { return O1(C("NSString"), "stringWithUTF8String:", (id)(s ? s : "")); }
static id strn(const char *s, size_t n) {
    return ((id(*)(id, SEL, const void *, unsigned long, unsigned long))msg)(
        O0(C("NSString"), "alloc"), S("initWithBytes:length:encoding:"), s, n, 4);
}
static const char *utf8(id s) { return s ? (const char *)O0(s, "UTF8String") : ""; }
static id colour(const char *name) { return O0(C("NSColor"), name); }
/* The system font for a FortUI text style at `size` points. */
static id font(int style, double size) {
    id f = C("NSFont");
    if (size <= 0) size = 13;
    if (style == STYLE_CODE)
        return ((id(*)(id, SEL, double, double))msg)(f, S("monospacedSystemFontOfSize:weight:"),
                                                     size, 0.0);
    if (style == STYLE_TITLE || style == STYLE_HEADING)
        return ((id(*)(id, SEL, double, double))msg)(f, S("systemFontOfSize:weight:"), size, 0.3);
    return ((id(*)(id, SEL, double))msg)(f, S("systemFontOfSize:"), size);
}
static id tone_colour(int tone) {
    switch (tone) {
    case 1: case 11: return colour("systemGreenColor");
    case 2: case 12: return colour("systemRedColor");
    case 3: case 7: return colour("secondaryLabelColor");
    case 4: return colour("controlAccentColor");
    case 5: return colour("systemPinkColor");
    case 6: return colour("systemBrownColor");
    case 8: case 9: return colour("systemTealColor");
    case 10: return colour("systemOrangeColor");
    case 13: return colour("systemPurpleColor");
    case 14: return colour("linkColor");
    case 17: return colour("systemOrangeColor");
    default: return colour("labelColor");
    }
}

static id piece(const char *s, size_t n, id f, int tone) {
    id keys[2] = {str("NSFont"), str("NSColor")};
    id vals[2] = {f, tone_colour(tone)};
    id attrs = ((id(*)(id, SEL, id *, id *, unsigned long))msg)(
        C("NSDictionary"), S("dictionaryWithObjects:forKeys:count:"), vals, keys, 2);
    id text = strn(s, n);
    id p = ((id(*)(id, SEL, id, id))msg)(O0(C("NSAttributedString"), "alloc"),
                                         S("initWithString:attributes:"), text, attrs);
    V0(text, "release");
    return p;
}

/* Bytes s[0, n), which start at byte `offset` of the text that `runs`
 * ("end:tone,...", 1-based ends) colour, as an attributed string. */
static id attributed(const char *s, size_t n, const char *runs, size_t offset, id f) {
    id out = O0(O0(C("NSMutableAttributedString"), "alloc"), "init");
    size_t at = 0, start = 0;
    const char *r = runs ? runs : "";
    while (at < n) {
        size_t end = (size_t)-1;
        int tone = 0;
        if (*r) {
            char *q;
            end = (size_t)strtol(r, &q, 10);
            r = q;
            if (*r == ':') r++;
            tone = (int)strtol(r, &q, 10);
            r = q;
            if (*r == ',') r++;
        }
        /* this run covers text bytes [start, end) */
        size_t from = start > offset + at ? start - offset : at;
        size_t to = end == (size_t)-1 ? n : (end > offset ? end - offset : 0);
        if (to > n) to = n;
        if (to > from) {
            id p = piece(s + from, to - from, f, tone);
            V1(out, "appendAttributedString:", p);
            V0(p, "release");
            at = to;
        }
        if (end == (size_t)-1) break;
        start = end;
    }
    return out;
}

/* Logical width of UTF-8 s[0, n) in the system font (FortUI's text layout). */
double fortui_appkit_text_width(const char *s, long n, double size, int style) {
    if (!setup()) return 0;
    id pool = O0(C("NSAutoreleasePool"), "new");
    id f = font(style == 3 ? STYLE_CODE : style == 2 ? STYLE_HEADING : 0, size);
    id p = piece(s, (size_t)n, f, 0);
    sz_t z = ((sz_t(*)(id, SEL))msg)(p, S("size"));
    V0(p, "release");
    V0(pool, "drain");
    return z.w;
}

/* --- the runtime classes ------------------------------------------------------------------- */

/* Root views are flipped (y down, as FortUI lays out) and transparent to the
 * pointer where they have no control, so fortwin's view gets it there. */
static signed char root_flipped(id self, SEL sel) { (void)self; (void)sel; return 1; }
static id root_hit(id self, SEL sel, pt_t p) {
    super_t sup = {self, C("NSView")};
    id hit = ((id(*)(super_t *, SEL, pt_t))msg_super)(&sup, sel, p);
    return hit == self ? NULL : hit;
}

/* Glass is decoration: a press on it reaches FortUI's painted controls
 * underneath, as one on the root does. */
static const char *glass_base;
static id glass_hit(id self, SEL sel, pt_t p) {
    super_t sup = {self, C(glass_base)};
    id hit = ((id(*)(super_t *, SEL, pt_t))msg_super)(&sup, sel, p);
    return hit == self ? NULL : hit;
}

static void on_action(id self, SEL sel, id sender) {
    (void)self; (void)sel;
    entry_t *e = entry_of_view(sender);
    if (!e) return;
    switch (e->kind) {
    case UI_TEXT_INPUT: post(HOST_SUBMIT, e->id, NULL); break;
    case UI_LIST_BOX: {
        long row = L0(e->inner, "clickedRow");
        char v[32];
        post(HOST_FOCUS, e->id, NULL);
        if (row >= 0) {
            snprintf(v, sizeof v, "%ld", row + 1);
            post(HOST_VALUE, e->id, v);
        }
        break;
    }
    case UI_SLIDER: {
        char v[64];
        snprintf(v, sizeof v, "%.10g", ((double(*)(id, SEL))msg)(sender, S("doubleValue")));
        post(HOST_VALUE, e->id, v);
        break;
    }
    case UI_SELECT: {
        char v[32];
        snprintf(v, sizeof v, "%ld", L0(sender, "indexOfSelectedItem") + 1);
        post(HOST_VALUE, e->id, v);
        break;
    }
    case KIND_TABS: {
        long seg = L0(sender, "selectedSegment");
        if (seg >= 0 && seg < e->nids) post(HOST_ACTIVATE, e->ids[seg], NULL);
        break;
    }
    default: post(HOST_ACTIVATE, e->id, NULL);
    }
}

/* A command of the open menu (its tag is its place among the menu's nodes). */
static entry_t *open_menu;
static void on_menu(id self, SEL sel, id item) {
    (void)self; (void)sel;
    long tag = L0(item, "tag");
    if (open_menu && tag >= 0 && tag < open_menu->nids) {
        post(HOST_ACTIVATE, open_menu->ids[tag], NULL);
        open_menu->value = 1;
    }
}
static void on_double(id self, SEL sel, id sender) {
    (void)self; (void)sel;
    entry_t *e = entry_of_view(sender);
    if (e) post(HOST_SUBMIT, e->id, NULL);
}
static void on_field_change(id self, SEL sel, id note) {
    (void)self; (void)sel;
    id field = O0(note, "object");
    entry_t *e = entry_of_view(field);
    if (!e || syncing) return;
    const char *v = utf8(e->kind == UI_TEXT_AREA ? O0(field, "string") : O0(field, "stringValue"));
    changed(&e->body, v);
    free(e->said[7]);
    memmove(e->said + 1, e->said, 7 * sizeof(char *));
    e->said[0] = strdup(v);
    post(HOST_VALUE, e->id, v);
}
static void on_begin(id self, SEL sel, id note) {
    (void)self; (void)sel;
    entry_t *e = entry_of_view(O0(note, "object"));
    if (e && !syncing) post(HOST_FOCUS, e->id, NULL);
}
static long rows_of(id self, SEL sel, id table) {
    (void)self; (void)sel;
    entry_t *e = entry_of_view(table);
    return e ? e->rows : 0;
}
/* A row of a list: a reused cell view with one label, centred in the row.
 * The selected row of the list with the focus sits on the accent colour and
 * takes the selection's text colour; elsewhere the tones stay. */
static id row_view(id self, SEL sel, id table, id column, long row) {
    (void)self; (void)sel; (void)column;
    entry_t *e = entry_of_view(table);
    if (!e || row < 0 || row >= e->rows) return NULL;
    id cell = O1(table, "makeViewWithIdentifier:owner:", str("fortui-row"));
    id text;
    if (!cell) {
        cell = O0(O0(C("NSTableCellView"), "alloc"), "init");
        V0(cell, "autorelease");
        V1(cell, "setIdentifier:", str("fortui-row"));
        text = O1(C("NSTextField"), "labelWithString:", str(""));
        VL(text, "setLineBreakMode:", 4);
        VL(text, "setAutoresizingMask:", 2 | 8 | 32);
        V1(cell, "addSubview:", text);
        V1(cell, "setTextField:", text);
    }
    text = O0(cell, "textField");
    id shown = e->items[row];
    if (row == e->emphasized) {
        shown = O0(e->items[row], "mutableCopy");
        V0(shown, "autorelease");
        ((void(*)(id, SEL, id, id, range_t))msg)(shown, S("addAttribute:value:range:"),
            str("NSColor"), colour("alternateSelectedControlTextColor"),
            (range_t){0, (unsigned long)L0(shown, "length")});
    }
    V1(text, "setAttributedStringValue:", shown);
    double rh = ((double(*)(id, SEL))msg)(table, S("rowHeight"));
    double width = ((double(*)(id, SEL))msg)(column, S("width"));
    sz_t fit = ((sz_t(*)(id, SEL))msg)(text, S("fittingSize"));
    VR(cell, "setFrame:", rect(0, 0, width, rh));
    VR(text, "setFrame:", rect(0, (rh - fit.h) / 2, width, fit.h));
    return cell;
}
static void on_select(id self, SEL sel, id note) {
    (void)self; (void)sel;
    entry_t *e = entry_of_view(O0(note, "object"));
    if (!e || syncing) return;
    long row = L0(e->inner, "selectedRow");
    if (row < 0) return;
    char v[32];
    snprintf(v, sizeof v, "%ld", row + 1);
    e->value = row + 1;
    post(HOST_VALUE, e->id, v);
}

static int setup(void) {
    if (msg) return 1;
    cls_ = dlsym(RTLD_DEFAULT, "objc_getClass");
    sel_ = dlsym(RTLD_DEFAULT, "sel_registerName");
    msg = dlsym(RTLD_DEFAULT, "objc_msgSend");
    msg_super = dlsym(RTLD_DEFAULT, "objc_msgSendSuper");
    if (!cls_ || !sel_ || !msg || !msg_super || !C("NSView")) {
        msg = NULL;
        return 0;
    }
    id (*make)(id, const char *, size_t) = dlsym(RTLD_DEFAULT, "objc_allocateClassPair");
    void (*done)(id) = dlsym(RTLD_DEFAULT, "objc_registerClassPair");
    signed char (*add)(id, SEL, void *, const char *) = dlsym(RTLD_DEFAULT, "class_addMethod");
    id r = make(C("NSView"), "FortuiNativeRoot", 0);
    add(r, S("isFlipped"), (void *)root_flipped, "c@:");
    add(r, S("hitTest:"), (void *)root_hit, "@@:{CGPoint=dd}");
    done(r);
    glass_base = C("NSGlassEffectView") ? "NSGlassEffectView" : "NSVisualEffectView";
    id g = make(C(glass_base), "FortuiGlass", 0);
    add(g, S("hitTest:"), (void *)glass_hit, "@@:{CGPoint=dd}");
    done(g);
    id t = make(C("NSObject"), "FortuiNativeTarget", 0);
    add(t, S("fortuiAction:"), (void *)on_action, "v@:@");
    add(t, S("fortuiMenu:"), (void *)on_menu, "v@:@");
    add(t, S("fortuiDouble:"), (void *)on_double, "v@:@");
    add(t, S("controlTextDidChange:"), (void *)on_field_change, "v@:@");
    add(t, S("textDidChange:"), (void *)on_field_change, "v@:@");
    add(t, S("controlTextDidBeginEditing:"), (void *)on_begin, "v@:@");
    add(t, S("textDidBeginEditing:"), (void *)on_begin, "v@:@");
    add(t, S("numberOfRowsInTableView:"), (void *)rows_of, "q@:@");
    add(t, S("tableView:viewForTableColumn:row:"), (void *)row_view, "@@:@@q");
    add(t, S("tableViewSelectionDidChange:"), (void *)on_select, "v@:@");
    done(t);
    target = O0(t, "new");
    return 1;
}

/* --- view factories ------------------------------------------------------------------------ */

static id alloc_frame(const char *cls, rc_t r) {
    return ((id(*)(id, SEL, rc_t))msg)(O0(C(cls), "alloc"), S("initWithFrame:"), r);
}

static id glass(rc_t r, double radius) {
    id g = alloc_frame("FortuiGlass", r);
    if (C("NSGlassEffectView")) {
        VD(g, "setCornerRadius:", radius);
    } else {
        VL(g, "setMaterial:", 7);
        VL(g, "setBlendingMode:", 1);
        VL(g, "setState:", 1);
        VB(g, "setWantsLayer:", 1);
        VD(O0(g, "layer"), "setCornerRadius:", radius);
    }
    return g;
}

static id label(void) {
    id l = O1(C("NSTextField"), "labelWithString:", str(""));
    V0(l, "retain");
    return l;
}

static id scrolled(id inner, rc_t r) {
    id sv = alloc_frame("NSScrollView", r);
    VB(sv, "setHasVerticalScroller:", 1);
    VB(sv, "setAutohidesScrollers:", 1);
    VB(sv, "setDrawsBackground:", 0);
    VL(sv, "setBorderType:", 0);
    V1(sv, "setDocumentView:", inner);
    return sv;
}

static id make_table(int code) {
    id table = alloc_frame("NSTableView", rect(0, 0, 100, 100));
    id col = O1(O0(C("NSTableColumn"), "alloc"), "initWithIdentifier:", str("c"));
    VL(col, "setResizingMask:", 1);
    V1(table, "addTableColumn:", col);
    V0(col, "release");
    V1(table, "setHeaderView:", NULL);
    VL(table, "setColumnAutoresizingStyle:", 0);
    VL(table, "setStyle:", code ? 1 : 3);
    VD(table, "setRowHeight:", code ? 17 : 24);
    V1(table, "setBackgroundColor:", colour("clearColor"));
    VL(table, "setFocusRingType:", 1);
    VB(table, "setAllowsEmptySelection:", 1);
    V1(table, "setDataSource:", target);
    V1(table, "setDelegate:", target);
    V1(table, "setTarget:", target);
    ((void(*)(id, SEL, SEL))msg)(table, S("setAction:"), S("fortuiAction:"));
    ((void(*)(id, SEL, SEL))msg)(table, S("setDoubleAction:"), S("fortuiDouble:"));
    return table;
}

/* --- one frame ----------------------------------------------------------------------------- */

/* The system symbol (SF Symbols) of a FortUI symbol name, or NULL. */
static id symbol(const char *name) {
    static const char *map[][2] = {
        {"object-select", "checkmark"}, {"dialog-ok", "checkmark"}, {"window-close", "xmark"},
        {"dialog-cancel", "xmark"}, {"list-add", "plus"}, {"list-remove", "minus"},
        {"pan-down", "chevron.down"}, {"pan-up", "chevron.up"}, {"pan-start", "chevron.left"},
        {"pan-end", "chevron.right"}, {"edit-find", "magnifyingglass"},
        {"open-menu", "line.3.horizontal"}, {"view-more", "ellipsis"},
        {"view-filter", "line.3.horizontal.decrease"}, {"go-up", "arrow.up"},
        {"go-down", "arrow.down"}, {"go-previous", "arrow.left"}, {"go-next", "arrow.right"},
        {"go-top", "arrow.up.to.line"}, {"go-bottom", "arrow.down.to.line"},
        {"edit-undo", "arrow.uturn.backward"}, {"edit-redo", "arrow.uturn.forward"},
        {"dialog-information", "info.circle"}, {"help-about", "info.circle"},
        {"dialog-warning", "exclamationmark.triangle"}, {"dialog-error", "xmark.octagon"},
        {"mail-send", "paperplane"}, {"draw-freehand", "pencil"}, {"draw-eraser", "eraser"},
        {"view-reveal", "eye"}, {"changes-prevent", "lock"}, {"avatar-default", "person"},
        {"system-users", "person.2"}, {"internet-chat", "bubble.left"},
        {"applications-internet", "globe"}, {"vcs-branch", "arrow.triangle.branch"},
        {"vcs-merge", "arrow.triangle.merge"}, {"view-refresh", "arrow.clockwise"},
        {"edit-delete", "trash"}, {"preferences-system", "gearshape"}, {"go-home", "house"},
        {"emblem-favorite", "star"}, {"package-x-generic", "cube"},
        {"applications-science", "cpu"}, {"preferences-desktop-locale", "character.bubble"},
        {"document-new", "doc.badge.plus"}, {"document-save", "square.and.arrow.down"},
        {"folder", "folder"}, {"document-open", "folder"}, {"format-text-bold", "bold"},
        {"format-text-italic", "italic"}, {"format-text-underline", "underline"},
        {"format-justify-left", "text.alignleft"},
        {"format-justify-center", "text.aligncenter"},
        {"format-justify-right", "text.alignright"}, {"format-justify-fill", "text.justify"},
        {"format-list-unordered", "list.bullet"}, {"format-list-ordered", "list.number"},
        {"format-indent-more", "increase.indent"}, {"format-indent-less", "decrease.indent"},
        {"image-x-generic", "photo"}, {"insert-image", "photo.badge.plus"},
        {"insert-table", "tablecells"}, {"zoom-in", "plus.magnifyingglass"},
        {"zoom-out", "minus.magnifyingglass"},
        {"zoom-fit-best", "arrow.up.left.and.arrow.down.right"},
        {"zoom-original", "1.magnifyingglass"}, {"document-export", "square.and.arrow.up"},
        {"insert-page-break", "rectangle.split.1x2"}, {"edit-cut", "scissors"},
        {"edit-copy", "doc.on.doc"}, {"edit-paste", "doc.on.clipboard"},
        {"document-print", "printer"}, {"object-rotate-left", "rotate.left"},
        {"object-rotate-right", "rotate.right"},
        {"object-flip-horizontal", "arrow.left.and.right.righttriangle.left.righttriangle.right"},
        {"object-flip-vertical", "arrow.up.and.down.righttriangle.up.righttriangle.down"},
        {"edit-select-all", "selection.pin.in.out"}, {"edit-clear", "xmark.square"}, {"media-playback-start", "play"},
        {"transform-move", "arrow.up.and.down.and.arrow.left.and.right"},
        {"select-rectangular", "rectangle.dashed"}, {"select-ellipse", "circle.dashed"},
        {"select-lasso", "lasso"}, {"select-magic-wand", "wand.and.stars"},
        {"image-crop", "crop"}, {"color-picker", "eyedropper"}, {"object-straighten", "level"},
        {"view-statistics", "chart.bar"},
        {"image-resize", "arrow.up.left.and.down.right.magnifyingglass"},
        {"image-sharpen", "triangle.lefthalf.filled"}, {"color-management", "paintpalette"}};
    for (size_t k = 0; k < sizeof map / sizeof map[0]; k++)
        if (!strcmp(map[k][0], name))
            return ((id(*)(id, SEL, id, id))msg)(C("NSImage"),
                S("imageWithSystemSymbolName:accessibilityDescription:"), str(map[k][1]), str(name));
    return NULL;
}

#define NF 27
typedef struct { int kind, parent; double x, y, w, h; char *look, *id; } box_t;

static int overlay_of(box_t *boxes, int nb, int b) {
    for (int guard = 0; b >= 1 && b <= nb && guard < 256; guard++) {
        int k = boxes[b - 1].kind;
        if (k == KIND_DIALOG || k == KIND_TOASTS || k == KIND_POPUP) return k;
        b = boxes[b - 1].parent;
    }
    return 0;
}

static void place(entry_t *e, id parent, rc_t r, int below) {
    if (O0(e->view, "superview") != parent) {
        if (below)
            ((void(*)(id, SEL, id, long, id))msg)(parent, S("addSubview:positioned:relativeTo:"),
                                                  e->view, -1, NULL);
        else
            V1(parent, "addSubview:", e->view);
    }
    VR(e->view, "setFrame:", r);
}

/* The user edits this field or text view now: the text is the view's, and
 * the application's echo of it, a frame behind, must not overwrite it. */
static int editing(entry_t *e, id window) {
    id fr = O0(window, "firstResponder");
    if (!fr) return 0;
    if (fr == e->inner) return 1;
    return B1(fr, "isKindOfClass:", C("NSText")) && O0(fr, "delegate") == e->inner;
}

static void focus(entry_t *e, id window, int focused) {
    if (!focused || !B0(window, "isKeyWindow")) return;
    id fr = O0(window, "firstResponder");
    if (fr == e->inner) return;
    if (e->kind == UI_TEXT_INPUT && B1(fr, "isKindOfClass:", C("NSText")) &&
        O0(fr, "delegate") == e->inner)
        return;
    V1(window, "makeFirstResponder:", e->inner);
}

/* A segment of a segmented control: a tab, or a button of a segmented row. */
static int segment(box_t *boxes, int nb, int kind, int box) {
    if (kind == UI_TAB) return 1;
    return kind == UI_BUTTON && box >= 1 && box <= nb && boxes[box - 1].look &&
           strcmp(boxes[box - 1].look, "fui-segmented") == 0;
}

/* What a control says on hover, and its name for a screen reader where its text is none. */
static void describe(entry_t *e, char **f, int nf) {
    const char *tip = nf > 22 ? f[22] : "", *name = nf > 26 && *f[26] ? f[26] : tip;
    if (changed(&e->tip, tip)) V1(e->view, "setToolTip:", *tip ? str(tip) : NULL);
    if (*name && changed(&e->name, name)) V1(e->inner, "setAccessibilityLabel:", str(name));
}

static void realize(id window, char **f, int nf, box_t *boxes, int nb) {
    int kind = atoi(f[0]), flags = atoi(f[6]), style = atoi(f[10]), tone = atoi(f[14]);
    if (segment(boxes, nb, kind, atoi(f[12]))) return; /* see tab_rows */
    int fresh, layer = overlay_of(boxes, nb, atoi(f[12]));
    double x = atof(f[2]), y = atof(f[3]), w = atof(f[4]), h = atof(f[5]);
    const char *text = f[15], *body = nf > 16 ? f[16] : "", *runs = nf > 17 ? f[17] : "";
    id parent = layer ? overlay : root;
    entry_t *e;
    rc_t r = rect(x, y, w, h);
    switch (kind) {
    case UI_TEXT:
        e = entry_named(f[1], kind, &fresh);
        if (fresh) e->view = e->inner = label();
        int lines = h > 2 * atof(f[11]);
        if (changed(&e->text, text) || e->flags != flags) {
            V1(e->view, "setFont:", font(style, atof(f[11])));
            V1(e->view, "setTextColor:", tone_colour(tone));
            VL(e->view, "setLineBreakMode:", (flags & F_ELLIPSIS) ? 4 : 2);
            VB(O0(e->view, "cell"), "setWraps:", lines);
            if (lines) VL(e->view, "setLineBreakMode:", 0);
            V1(e->view, "setStringValue:", str(text));
        }
        /* A label insets its text by 2 points on each side; it clips unless it has several lines. */
        place(e, parent, rect(x - 2, y, w + ((flags & F_ELLIPSIS) ? 4 : 12), h), 0);
        break;
    case UI_ICON: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            const char *sym = tone == 1 ? "checkmark.circle.fill" : tone == 2 ? "xmark.octagon.fill"
                            : tone == 17 ? "exclamationmark.triangle.fill" : "info.circle.fill";
            id img = ((id(*)(id, SEL, id, id))msg)(C("NSImage"),
                S("imageWithSystemSymbolName:accessibilityDescription:"), str(sym), NULL);
            e->view = e->inner = O1(C("NSImageView"), "imageViewWithImage:", img);
            V0(e->view, "retain");
            V1(e->view, "setContentTintColor:", tone_colour(tone));
        }
        place(e, parent, r, 0);
        break;
    }
    case UI_BUTTON:
    case UI_CHECKBOX:
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            if (kind == UI_CHECKBOX)
                e->view = ((id(*)(id, SEL, id, id, SEL))msg)(C("NSButton"),
                    S("checkboxWithTitle:target:action:"), str(text), target, S("fortuiAction:"));
            else
                e->view = ((id(*)(id, SEL, id, id, SEL))msg)(C("NSButton"),
                    S("buttonWithTitle:target:action:"), str(text), target, S("fortuiAction:"));
            V0(e->view, "retain");
            e->inner = e->view;
            if (kind == UI_BUTTON) {
                id img = symbol(nf > 25 ? f[25] : "");
                if (img) {
                    V1(e->view, "setImage:", img);
                    VL(e->view, "setImagePosition:", *text ? 7 : 1); /* leading, only */
                }
                VL(e->view, "setBezelStyle:", C("NSGlassEffectView") ? 16 : 1);
                VL(e->view, "setControlSize:", 3);
                if (atoi(nf > 20 ? f[20] : "0") == 1) V1(e->view, "setKeyEquivalent:", str("\r"));
            }
        }
        if (changed(&e->text, text) && *text) V1(e->view, "setTitle:", str(text));
        VB(e->view, "setEnabled:", !(flags & F_DISABLED));
        if (kind == UI_CHECKBOX) VL(e->view, "setState:", (flags & F_CHECKED) ? 1 : 0);
        describe(e, f, nf);
        place(e, parent, r, 0);
        break;
    case UI_TEXT_INPUT:
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->view = e->inner = O1(C((flags & F_SECRET) ? "NSSecureTextField" : "NSTextField"),
                                      "textFieldWithString:", str(body));
            V0(e->view, "retain");
            VL(e->view, "setBezelStyle:", 1);
            VL(e->view, "setControlSize:", 3);
            V1(e->view, "setDelegate:", target);
            V1(e->view, "setTarget:", target);
            ((void(*)(id, SEL, SEL))msg)(e->view, S("setAction:"), S("fortuiAction:"));
            V1(e->view, "setPlaceholderString:", str(text));
            e->body = strdup(body);
        }
        if ((!editing(e, window) || !echo(e, body)) && changed(&e->body, body)) {
            syncing = 1;
            V1(e->view, "setStringValue:", str(body));
            syncing = 0;
            /* The caret after text that came in this way, as if typed. */
            id editor = O0(e->view, "currentEditor");
            if (editor) ((void(*)(id, SEL, range_t))msg)(editor, S("setSelectedRange:"),
                (range_t){L0(O0(e->view, "stringValue"), "length"), 0});
        }
        VB(e->view, "setEnabled:", !(flags & F_DISABLED));
        describe(e, f, nf);
        place(e, parent, r, 0);
        focus(e, window, flags & F_FOCUSED);
        break;
    case UI_TEXT_AREA:
    case UI_SCROLL_TEXT:
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->inner = alloc_frame("NSTextView", rect(0, 0, w, h));
            VB(e->inner, "setEditable:", kind == UI_TEXT_AREA);
            VB(e->inner, "setRichText:", 0);
            VL(e->inner, "setAutoresizingMask:", 2);
            ((void(*)(id, SEL, sz_t))msg)(e->inner, S("setTextContainerInset:"), (sz_t){8, 8});
            V1(e->inner, "setBackgroundColor:", colour("textBackgroundColor"));
            if (kind == UI_TEXT_AREA) V1(e->inner, "setDelegate:", target);
            e->view = scrolled(e->inner, r);
            VB(e->view, "setDrawsBackground:", 1);
            V1(e->view, "setBackgroundColor:", colour("textBackgroundColor"));
            VB(e->view, "setWantsLayer:", 1);
            VD(O0(e->view, "layer"), "setCornerRadius:", 10);
            VB(O0(e->view, "layer"), "setMasksToBounds:", 1);
            VD(O0(e->view, "layer"), "setBorderWidth:", 1);
            ((void(*)(id, SEL, void *))msg)(O0(e->view, "layer"), S("setBorderColor:"),
                                            (void *)O0(colour("separatorColor"), "CGColor"));
        }
        if (!(kind == UI_TEXT_AREA && editing(e, window) && echo(e, body)) &&
            (changed(&e->body, body) | changed(&e->runs, runs))) {
            id a = attributed(body, strlen(body), runs, 0, font(style, atof(f[11])));
            syncing = 1;
            V1(O0(e->inner, "textStorage"), "setAttributedString:", a);
            syncing = 0;
            V0(a, "release");
            if (kind == UI_SCROLL_TEXT) V1(e->inner, "scrollToBeginningOfDocument:", NULL);
            else ((void(*)(id, SEL, range_t))msg)(e->inner, S("setSelectedRange:"),
                (range_t){L0(O0(e->inner, "string"), "length"), 0});
        }
        describe(e, f, nf);
        place(e, parent, r, 0);
        if (kind == UI_TEXT_AREA) focus(e, window, flags & F_FOCUSED);
        break;
    case UI_LIST_BOX: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->inner = make_table(style == STYLE_CODE);
            e->view = scrolled(e->inner, r);
            if (style == STYLE_CODE) {
                /* Code sits in a rounded frame: the first and last lines keep clear
                 * of its corners. */
                typedef struct { double top, left, bottom, right; } insets_t;
                VB(e->view, "setAutomaticallyAdjustsContentInsets:", 0);
                ((void(*)(id, SEL, insets_t))msg)(e->view, S("setContentInsets:"),
                                                  (insets_t){6, 0, 6, 0});
                VB(e->view, "setDrawsBackground:", 1);
                V1(e->view, "setBackgroundColor:", colour("textBackgroundColor"));
                VB(e->view, "setWantsLayer:", 1);
                VD(O0(e->view, "layer"), "setCornerRadius:", 10);
                VB(O0(e->view, "layer"), "setMasksToBounds:", 1);
            }
        }
        if (changed(&e->body, body) | changed(&e->runs, runs)) {
            drop_rows(e);
            id fnt = font(style, atof(f[11]));
            size_t n = strlen(body), at = 0;
            for (size_t k = 0; k < n; k++)
                if (body[k] == '\n') e->rows++;
            e->items = calloc((size_t)e->rows + 1, sizeof(id));
            int row = 0;
            for (size_t k = 0; k <= n && row < e->rows; k++)
                if (k == n || body[k] == '\n') {
                    e->items[row++] = attributed(body + at, k - at, runs, at, fnt);
                    at = k + 1;
                }
            syncing = 1;
            V0(e->inner, "reloadData");
            syncing = 0;
            e->value = -1;
        }
        long sel = (long)atof(f[7]);
        if (sel != e->value) {
            e->value = sel;
            syncing = 1;
            if (sel >= 1 && sel <= e->rows) {
                id set = ((id(*)(id, SEL, unsigned long))msg)(C("NSIndexSet"),
                    S("indexSetWithIndex:"), (unsigned long)(sel - 1));
                ((void(*)(id, SEL, id, signed char))msg)(e->inner,
                    S("selectRowIndexes:byExtendingSelection:"), set, 0);
                VL(e->inner, "scrollRowToVisible:", sel - 1);
            } else {
                V1(e->inner, "deselectAll:", NULL);
            }
            syncing = 0;
        }
        place(e, parent, r, 0);
        {   /* One column as wide as the view (code: its longest line). */
            sz_t c = ((sz_t(*)(id, SEL))msg)(e->view, S("contentSize"));
            /* A source list indents its rounded rows by 20 points on the
             * left; as much less column centres them. */
            double width = style == STYLE_CODE ? c.w : c.w - 30;
            if (style == STYLE_CODE)
                for (int k = 0; k < e->rows; k++) {
                    sz_t z = ((sz_t(*)(id, SEL))msg)(e->items[k], S("size"));
                    if (z.w + 16 > width) width = z.w + 16;
                }
            id col = O0(O0(e->inner, "tableColumns"), "firstObject");
            VD(col, "setWidth:", width);
            VB(e->view, "setHasHorizontalScroller:", style == STYLE_CODE && width > c.w);
        }
        focus(e, window, flags & F_FOCUSED);
        {   /* The row on the accent: the selection of the list with the focus. */
            long emph = -1;
            if (B0(window, "isKeyWindow") && O0(window, "firstResponder") == e->inner)
                emph = L0(e->inner, "selectedRow");
            if (emph != e->emphasized) {
                id rows = O0(O0(C("NSMutableIndexSet"), "alloc"), "init");
                if (e->emphasized >= 0 && e->emphasized < e->rows)
                    ((void(*)(id, SEL, unsigned long))msg)(rows, S("addIndex:"),
                                                           (unsigned long)e->emphasized);
                if (emph >= 0) ((void(*)(id, SEL, unsigned long))msg)(rows, S("addIndex:"),
                                                                     (unsigned long)emph);
                e->emphasized = emph;
                ((void(*)(id, SEL, id, id))msg)(e->inner, S("reloadDataForRowIndexes:columnIndexes:"),
                    rows, ((id(*)(id, SEL, unsigned long))msg)(C("NSIndexSet"),
                                                               S("indexSetWithIndex:"), 0));
                V0(rows, "release");
            }
        }
        break;
    }
    case UI_GROUP: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) e->view = glass(r, 18);
        place(e, parent, r, 1);
        char tid[600];
        snprintf(tid, sizeof tid, "%s\x01title", f[1]);
        entry_t *t = entry_named(tid, UI_TEXT, &fresh);
        if (fresh) {
            t->view = t->inner = label();
            V1(t->view, "setFont:", font(STYLE_HEADING, 13));
        }
        if (changed(&t->text, text)) V1(t->view, "setStringValue:", str(text));
        V1(t->view, "setTextColor:", (flags & F_FOCUSED) ? colour("controlAccentColor")
                                                         : colour("secondaryLabelColor"));
        place(t, parent, rect(x + 16, y + 8, w - 32, 18), 0);
        t->seen = 1;
        break;
    }
    case UI_SLIDER: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->view = e->inner = alloc_frame("NSSlider", r);
            V1(e->view, "setTarget:", target);
            ((void(*)(id, SEL, SEL))msg)(e->view, S("setAction:"), S("fortuiAction:"));
            VB(e->view, "setContinuous:", 1);
        }
        VD(e->view, "setMinValue:", atof(f[8]));
        VD(e->view, "setMaxValue:", atof(f[9]));
        /* While the knob is dragged the slider's value is its own. */
        unsigned long held = ((unsigned long(*)(id, SEL))msg)(C("NSEvent"), S("pressedMouseButtons"));
        double now = ((double(*)(id, SEL))msg)(e->view, S("doubleValue"));
        if (!(held & 1) && now != atof(f[7])) VD(e->view, "setDoubleValue:", atof(f[7]));
        describe(e, f, nf);
        VB(e->view, "setEnabled:", !(flags & F_DISABLED));
        place(e, parent, r, 0);
        break;
    }
    case UI_SELECT: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->view = e->inner = ((id(*)(id, SEL, rc_t, signed char))msg)(
                O0(C("NSPopUpButton"), "alloc"), S("initWithFrame:pullsDown:"), r, 0);
            V1(e->view, "setTarget:", target);
            ((void(*)(id, SEL, SEL))msg)(e->view, S("setAction:"), S("fortuiAction:"));
        }
        describe(e, f, nf);
        if (changed(&e->body, body)) {
            V0(e->view, "removeAllItems");
            char *copy = strdup(body), *line = copy, *nl;
            for (; *line; line = nl + 1) {
                nl = strchr(line, '\n');
                if (nl) *nl = 0;
                if (*line) V1(e->view, "addItemWithTitle:", str(line));
                if (!nl) break;
            }
            free(copy);
            e->value = -1;
        }
        long chosen = (long)atof(f[7]);
        if (chosen != e->value) {
            e->value = chosen;
            VL(e->view, "selectItemAtIndex:", chosen >= 1 ? chosen - 1 : -1);
        }
        VB(e->view, "setEnabled:", !(flags & F_DISABLED));
        place(e, parent, r, 0);
        break;
    }
    case UI_LINK: {
        e = entry_named(f[1], kind, &fresh);
        if (fresh) {
            e->view = e->inner = ((id(*)(id, SEL, id, id, SEL))msg)(C("NSButton"),
                S("buttonWithTitle:target:action:"), str(text), target, S("fortuiAction:"));
            V0(e->view, "retain");
            VB(e->view, "setBordered:", 0);
        }
        if (changed(&e->text, text)) {
            id keys[2] = {str("NSColor"), str("NSFont")};
            id vals[2] = {colour("linkColor"), font(style, atof(f[11]))};
            id attrs = ((id(*)(id, SEL, id *, id *, unsigned long))msg)(
                C("NSDictionary"), S("dictionaryWithObjects:forKeys:count:"), vals, keys, 2);
            id title = ((id(*)(id, SEL, id, id))msg)(O0(C("NSAttributedString"), "alloc"),
                S("initWithString:attributes:"), str(text), attrs);
            V1(e->view, "setAttributedTitle:", title);
            V0(title, "release");
        }
        place(e, parent, rect(x - 2, y, w + 4, h), 0);
        break;
    }
    default:
        return;
    }
    e->flags = flags;
    e->seen = 1;
}

/* The node `rec` belongs to box `b` or one inside it. */
static int inside(box_t *boxes, int nb, int box, int b) {
    for (int guard = 0; box >= 1 && box <= nb && guard < 256; guard++) {
        if (box == b) return 1;
        box = boxes[box - 1].parent;
    }
    return 0;
}

static char *field(char *rec, int want, char *out, size_t cap) {
    int k = 0;
    char *p = rec;
    while (k < want && p) {
        p = strchr(p, 31);
        if (p) p++;
        k++;
    }
    if (!p) { out[0] = 0; return out; }
    char *q = strchr(p, 31);
    size_t n = q ? (size_t)(q - p) : strlen(p);
    if (n >= cap) n = cap - 1;
    memcpy(out, p, n);
    out[n] = 0;
    return out;
}

/* A row of tabs, or a segmented row of buttons, as one segmented control:
 * a segment per node of the box. */
static void tab_rows(id window, box_t *boxes, int nb, char **nodes, int nn) {
    (void)window;
    char buf[1024], ident[64];
    for (int b = 1; b <= nb; b++) {
        int count = 0, chosen = -1;
        double x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
        for (int k = 0; k < nn; k++) {
            int kind = atoi(field(nodes[k], 0, buf, sizeof buf));
            if (atoi(field(nodes[k], 12, buf, sizeof buf)) != b || !segment(boxes, nb, kind, b)) continue;
            double x = atof(field(nodes[k], 2, buf, sizeof buf)), y = atof(field(nodes[k], 3, buf, sizeof buf));
            double w = atof(field(nodes[k], 4, buf, sizeof buf)), h = atof(field(nodes[k], 5, buf, sizeof buf));
            if (x < x0) x0 = x;
            if (y < y0) y0 = y;
            if (x + w > x1) x1 = x + w;
            if (y + h > y1) y1 = y + h;
            if (atoi(field(nodes[k], 6, buf, sizeof buf)) & F_CHECKED) chosen = count;
            count++;
        }
        if (count == 0) continue;
        int fresh;
        snprintf(ident, sizeof ident, "\x01tabs%d", b);
        entry_t *e = entry_named(ident, KIND_TABS, &fresh);
        if (fresh) {
            e->view = e->inner = alloc_frame("NSSegmentedControl", rect(x0, y0, x1 - x0, y1 - y0));
            V1(e->view, "setTarget:", target);
            ((void(*)(id, SEL, SEL))msg)(e->view, S("setAction:"), S("fortuiAction:"));
        }
        for (int k = 0; k < e->nids; k++) free(e->ids[k]);
        free(e->ids);
        e->ids = calloc((size_t)count, sizeof(char *));
        e->nids = 0;
        VL(e->view, "setSegmentCount:", count);
        for (int k = 0; k < nn; k++) {
            int kind = atoi(field(nodes[k], 0, buf, sizeof buf));
            if (atoi(field(nodes[k], 12, buf, sizeof buf)) != b || !segment(boxes, nb, kind, b)) continue;
            e->ids[e->nids] = strdup(field(nodes[k], 1, buf, sizeof buf));
            ((void(*)(id, SEL, id, long))msg)(e->view, S("setLabel:forSegment:"),
                str(field(nodes[k], 15, buf, sizeof buf)), e->nids);
            /* the widths FortUI laid out, not the control's own */
            ((void(*)(id, SEL, double, long))msg)(e->view, S("setWidth:forSegment:"),
                atof(field(nodes[k], 4, buf, sizeof buf)) - 2.0, e->nids);
            ((void(*)(id, SEL, id, long))msg)(e->view, S("setImage:forSegment:"),
                symbol(field(nodes[k], 25, buf, sizeof buf)), e->nids);
            ((void(*)(id, SEL, signed char, long))msg)(e->view, S("setEnabled:forSegment:"),
                !(atoi(field(nodes[k], 6, buf, sizeof buf)) & F_DISABLED), e->nids);
            e->nids++;
        }
        VL(e->view, "setSelectedSegment:", chosen);
        int layer = overlay_of(boxes, nb, b);
        place(e, layer ? overlay : root, rect(x0, y0, x1 - x0, y1 - y0), 0);
        e->seen = 1;
    }
}

/* A popup of menu commands (a menu, a context menu) as the system's menu,
 * opened once when it appears; a command chosen activates its node, a menu
 * closed without one dismisses the popup. */
static int menu_items(box_t *boxes, int nb, char **nodes, int nn, int b) {
    char buf[64];
    int count = 0;
    for (int k = 0; k < nn; k++) {
        int kind = atoi(field(nodes[k], 0, buf, sizeof buf));
        if ((kind == UI_MENU_ITEM || kind == UI_SEPARATOR) &&
            inside(boxes, nb, atoi(field(nodes[k], 12, buf, sizeof buf)), b)) count++;
    }
    return count;
}

static void menus(box_t *boxes, int nb, char **nodes, int nn) {
    char buf[1024], ident[160];
    for (int b = 1; b <= nb; b++) {
        if (boxes[b - 1].kind != KIND_POPUP) continue;
        int count = menu_items(boxes, nb, nodes, nn, b);
        if (count == 0) continue;
        int fresh;
        snprintf(ident, sizeof ident, "\x01menu%s", boxes[b - 1].id);
        entry_t *e = entry_named(ident, KIND_MENU, &fresh);
        e->seen = 1;
        if (!fresh) continue;
        id menu = O1(O0(C("NSMenu"), "alloc"), "initWithTitle:", str(""));
        VB(menu, "setAutoenablesItems:", 0);
        e->ids = calloc((size_t)count, sizeof(char *));
        for (int k = 0; k < nn; k++) {
            int kind = atoi(field(nodes[k], 0, buf, sizeof buf));
            if (!(kind == UI_MENU_ITEM || kind == UI_SEPARATOR) ||
                !inside(boxes, nb, atoi(field(nodes[k], 12, buf, sizeof buf)), b)) continue;
            if (kind == UI_SEPARATOR) {
                V1(menu, "addItem:", O0(C("NSMenuItem"), "separatorItem"));
                continue;
            }
            int flags = atoi(field(nodes[k], 6, buf, sizeof buf));
            id item = ((id(*)(id, SEL, id, SEL, id))msg)(O0(C("NSMenuItem"), "alloc"),
                S("initWithTitle:action:keyEquivalent:"), str(field(nodes[k], 15, buf, sizeof buf)),
                S("fortuiMenu:"), str(""));
            V1(item, "setTarget:", target);
            id img = symbol(field(nodes[k], 25, buf, sizeof buf));
            if (img) V1(item, "setImage:", img);
            VL(item, "setTag:", e->nids);
            VB(item, "setEnabled:", !(flags & F_DISABLED));
            if (flags & 512) VL(item, "setState:", (flags & F_CHECKED) ? 1 : 0);
            V1(menu, "addItem:", item);
            V0(item, "release");
            e->ids[e->nids++] = strdup(field(nodes[k], 1, buf, sizeof buf));
        }
        open_menu = e;
        e->value = 0;
        int layer = overlay_of(boxes, nb, b);
        ((signed char(*)(id, SEL, id, pt_t, id))msg)(menu,
            S("popUpMenuPositioningItem:atLocation:inView:"), NULL,
            (pt_t){boxes[b - 1].x, boxes[b - 1].y}, layer ? overlay : root);
        if (!e->value) post(HOST_DISMISS, boxes[b - 1].id, NULL);
        open_menu = NULL;
        V0(menu, "release");
    }
}

/* A surface per dialog (a dimmed window under a glass panel) and per
 * notification (a glass capsule around its row). */
static void surfaces(box_t *boxes, int nb, char **nodes, int nn) {
    int fresh;
    char ident[64];
    for (int b = 1; b <= nb; b++) {
        box_t *x = &boxes[b - 1];
        if (x->kind == KIND_DIALOG) {
            snprintf(ident, sizeof ident, "\x01dim%d", b);
            entry_t *d = entry_named(ident, -1, &fresh);
            if (fresh) {
                d->view = alloc_frame("FortuiNativeRoot", rect(0, 0, 1, 1));
                VB(d->view, "setWantsLayer:", 1);
                id black = ((id(*)(id, SEL, double, double))msg)(C("NSColor"),
                    S("colorWithWhite:alpha:"), 0.0, 0.18);
                ((void(*)(id, SEL, void *))msg)(O0(d->view, "layer"), S("setBackgroundColor:"),
                                                (void *)O0(black, "CGColor"));
            }
            place(d, overlay, ((rc_t(*)(id, SEL))msg)(overlay, S("bounds")), 1);
            d->seen = 1;
            snprintf(ident, sizeof ident, "\x01dialog%d", b);
            entry_t *g = entry_named(ident, -1, &fresh);
            if (fresh) g->view = glass(rect(x->x, x->y, x->w, x->h), 22);
            VR(g->view, "setFrame:", rect(x->x, x->y, x->w, x->h));
            if (O0(g->view, "superview") != overlay)
                ((void(*)(id, SEL, id, long, id))msg)(overlay, S("addSubview:positioned:relativeTo:"),
                                                      g->view, 1, d->view);
            g->seen = 1;
        }
        if (x->kind == KIND_POPUP && !menu_items(boxes, nb, nodes, nn, b)) {
            /* a popup of other controls (a bubble, a picker) floats on glass */
            snprintf(ident, sizeof ident, "\x01popup%d", b);
            entry_t *g = entry_named(ident, -1, &fresh);
            if (fresh) g->view = glass(rect(x->x, x->y, x->w, x->h), 16);
            place(g, overlay, rect(x->x, x->y, x->w, x->h), 1);
            g->seen = 1;
        }
        if (x->look && strcmp(x->look, "fui-toast") == 0) {
            double x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
            for (int k = 0; k < nn; k++) {
                char *rec = nodes[k];
                int field = 0;
                double v[6] = {0};
                int box = 0;
                for (char *p = rec; *p && field <= 12; field++) {
                    char *q = strchr(p, 31);
                    if (field >= 2 && field <= 5) v[field] = atof(p);
                    if (field == 12) box = atoi(p);
                    if (!q) break;
                    p = q + 1;
                }
                if (box != b) continue;
                if (v[2] < x0) x0 = v[2];
                if (v[3] < y0) y0 = v[3];
                if (v[2] + v[4] > x1) x1 = v[2] + v[4];
                if (v[3] + v[5] > y1) y1 = v[3] + v[5];
            }
            if (x1 < x0) continue;
            snprintf(ident, sizeof ident, "\x01toast%d", b);
            entry_t *t = entry_named(ident, -1, &fresh);
            rc_t r = rect(x0 - 12, y0 - 6, x1 - x0 + 18, y1 - y0 + 12);
            if (fresh) t->view = glass(r, (y1 - y0 + 12) / 2);
            place(t, overlay, r, 1);
            t->seen = 1;
        }
    }
}

static int split(char *s, char sep, char **out, int cap) {
    int n = 0;
    out[n++] = s;
    for (char *p = s; *p && n < cap; p++)
        if (*p == sep) {
            *p = 0;
            out[n++] = p + 1;
        }
    return n;
}

/* Realize a frame in `window` (an NSWindow); `painted`: FortUI drew pixels of
 * its own under the controls (else the window shows the desktop's material).
 * 0 when AppKit is unavailable. */
int fortui_appkit_present(void *window, const char *records, long n, int painted) {
    static int is_painted = -1;
    if (!window || !setup()) return 0;
    id pool = O0(C("NSAutoreleasePool"), "new");
    id content = O0((id)window, "contentView");
    if (!root || window_shown != window) {
        rc_t b = ((rc_t(*)(id, SEL))msg)(content, S("bounds"));
        backdrop = alloc_frame("NSVisualEffectView", b);
        VL(backdrop, "setMaterial:", 21);
        VL(backdrop, "setBlendingMode:", 0);
        VL(backdrop, "setState:", 0);
        VL(backdrop, "setAutoresizingMask:", 18);
        V1(content, "addSubview:", backdrop);
        root = alloc_frame("FortuiNativeRoot", b);
        VL(root, "setAutoresizingMask:", 18);
        V1(content, "addSubview:", root);
        overlay = alloc_frame("FortuiNativeRoot", b);
        VL(overlay, "setAutoresizingMask:", 18);
        V1(content, "addSubview:", overlay);
        window_shown = window;
        is_painted = -1;
    }
    if (is_painted != painted) { /* each of these has AppKit lay out its title bar */
        is_painted = painted;
        VB(backdrop, "setHidden:", painted);
        /* Without pixels of FortUI's own, the window is see-through so the
         * material behind the controls shows the desktop, not a flat colour. */
        id layer = O0(content, "layer");
        VB((id)window, "setOpaque:", painted);
        V1((id)window, "setBackgroundColor:", painted ? colour("windowBackgroundColor")
                                                      : colour("clearColor"));
        if (layer) {
            VB(layer, "setOpaque:", painted);
            if (!painted) V1(layer, "setContents:", NULL);
        }
    }
    char *buf = malloc((size_t)n + 1);
    memcpy(buf, records, (size_t)n);
    buf[n] = 0;
    int cap = 4096, nr = 0, nb = 0, nn = 0;
    char **recs = malloc(sizeof(char *) * (size_t)cap);
    for (char *p = buf, *q; *p; p = q + 1) {
        q = strchr(p, 30);
        if (q) *q = 0;
        if (nr == cap) recs = realloc(recs, sizeof(char *) * (size_t)(cap *= 2));
        recs[nr++] = p;
        if (!q) break;
    }
    box_t *boxes = calloc((size_t)nr + 1, sizeof *boxes);
    char **nodes = malloc(sizeof(char *) * ((size_t)nr + 1));
    char **copies = malloc(sizeof(char *) * ((size_t)nr + 1));
    for (int k = 0; k < nr; k++) {
        if (recs[k][0] == 'B' && recs[k][1] == 31) {
            char *f[24];
            int m = split(recs[k], 31, f, 24);
            box_t *x = &boxes[nb++];
            x->kind = atoi(f[1]);
            x->parent = atoi(f[2]);
            x->look = m > 8 ? f[8] : "";
            x->id = m > 7 ? f[7] : "";
            if (m > 19) {
                x->x = atof(f[16]);
                x->y = atof(f[17]);
                x->w = atof(f[18]);
                x->h = atof(f[19]);
            }
        } else {
            copies[nn] = strdup(recs[k]);
            nodes[nn++] = recs[k];
        }
    }
    for (int k = 0; k < n_entries; k++) entries[k]->seen = 0;
    surfaces(boxes, nb, copies, nn);
    int anonymous = 0;
    for (int k = 0; k < nn; k++) {
        char *f[NF], key[32];
        int m = split(nodes[k], 31, f, NF);
        if (m < 16) continue;
        /* Nodes without an id (plain text) are known by their order. */
        if (!*f[1]) {
            snprintf(key, sizeof key, "\x02%d", anonymous++);
            f[1] = key;
        }
        realize((id)window, f, m, boxes, nb);
    }
    tab_rows((id)window, boxes, nb, copies, nn);
    menus(boxes, nb, copies, nn);
    int kept = 0;
    for (int k = 0; k < n_entries; k++) {
        if (entries[k]->seen) entries[kept++] = entries[k];
        else drop(entries[k]);
    }
    n_entries = kept;
    for (int k = 0; k < nn; k++) free(copies[k]);
    free(copies);
    free(nodes);
    free(boxes);
    free(recs);
    free(buf);
    V0(pool, "drain");
    return 1;
}

#else
int fortui_appkit_present(void *window, const char *records, long n, int painted) {
    (void)window; (void)records; (void)n; (void)painted;
    return 0;
}
int fortui_appkit_pending(void) { return 0; }
void fortui_appkit_appearance(int mode) { (void)mode; }
double fortui_appkit_text_width(const char *s, long n, double size, int style) {
    (void)s; (void)n; (void)size; (void)style;
    return 0;
}
int fortui_appkit_event(int *kind, char *ident, int idcap, char *value, int valcap) {
    (void)kind; (void)ident; (void)idcap; (void)value; (void)valcap;
    return 0;
}
#endif
