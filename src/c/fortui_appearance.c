/* The desktop owns appearance schedules. Unknown preferences mean light. */
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <ctype.h>
#ifdef _WIN32
#include <windows.h>
int fortui_system_appearance(void) {
    HMODULE lib = LoadLibraryW(L"advapi32.dll");
    if (!lib) return 0;
    typedef LSTATUS (WINAPI *read_t)(HKEY,LPCWSTR,LPCWSTR,DWORD,LPDWORD,PVOID,LPDWORD);
    read_t read = (read_t)GetProcAddress(lib, "RegGetValueW");
    DWORD light = 1, size = sizeof light;
    LONG rc = read ? read(HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size) : -1;
    FreeLibrary(lib);
    return rc == ERROR_SUCCESS ? (light ? 2 : 1) : 0;
}
#elif defined(__APPLE__)
#include <dlfcn.h>
int fortui_system_appearance(void) {
    static void *lib;
    if (!lib) lib = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_LAZY);
    if (!lib) return 0;
    void *(*cls)(const char *) = dlsym(RTLD_DEFAULT, "objc_getClass");
    void *(*sel)(const char *) = dlsym(RTLD_DEFAULT, "sel_registerName");
    void *(*msg)(void *, void *) = dlsym(RTLD_DEFAULT, "objc_msgSend");
    void *(*msg1)(void *, void *, const void *) = dlsym(RTLD_DEFAULT, "objc_msgSend");
    if (!cls || !sel || !msg) return 0;
    void *defaults = msg(cls("NSUserDefaults"), sel("standardUserDefaults"));
    void *key = msg1(cls("NSString"), sel("stringWithUTF8String:"), "AppleInterfaceStyle");
    void *value = msg1(defaults, sel("stringForKey:"), key);
    const char *name = value ? msg(value, sel("UTF8String")) : NULL;
    return name && strcmp(name, "Dark") == 0 ? 1 : 2;
}
#elif defined(__EMSCRIPTEN__)
/* Implemented by the browser host's matchMedia query. */
#else
#include <unistd.h>
#include <stdint.h>
#include <stddef.h>
#include <poll.h>
#include <time.h>
#include <sys/socket.h>
#include <sys/un.h>
/* The settings portal is asked over the session bus directly, which takes a
 * fraction of a millisecond. A helper program would cost 20 at each start.
 * Source: D-Bus Specification, "Authentication Protocol", "Message Protocol". */
#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif
enum { PATIENCE = 250 }; /* ms, for a portal that has to be started first */

typedef struct { unsigned char b[1024]; size_t n; } message_t;

static void align(message_t *m, size_t a) { while (m->n % a) m->b[m->n++] = 0; }
static void number(message_t *m, uint32_t v) {
    align(m, 4);
    for (int i = 0; i < 4; ++i) m->b[m->n++] = (unsigned char)(v >> 8 * i);
}
static void string(message_t *m, const char *s) {
    size_t n = strlen(s);
    number(m, (uint32_t)n);
    memcpy(m->b + m->n, s, n + 1);
    m->n += n + 1;
}
static void field(message_t *m, int code, char type, const char *value) {
    align(m, 8);
    m->b[m->n++] = (unsigned char)code;
    m->b[m->n++] = 1; m->b[m->n++] = (unsigned char)type; m->b[m->n++] = 0;
    if (type != 'g') { string(m, value); return; }
    size_t n = strlen(value);
    m->b[m->n++] = (unsigned char)n;
    memcpy(m->b + m->n, value, n + 1);
    m->n += n + 1;
}
static uint32_t number_at(const unsigned char *p) {
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
/* A call with `count` strings as its arguments. */
static message_t call(uint32_t serial, const char *to, const char *path, const char *interface,
                      const char *member, int count, const char *const *args) {
    message_t m = {{'l', 1, 0, 1}, 4}, body = {{0}, 0};
    for (int i = 0; i < count; ++i) string(&body, args[i]);
    number(&m, (uint32_t)body.n);
    number(&m, serial);
    number(&m, 0); /* length of the fields, set below */
    field(&m, 1, 'o', path);
    field(&m, 2, 's', interface);
    field(&m, 3, 's', member);
    field(&m, 6, 's', to);
    if (count) field(&m, 8, 'g', count == 2 ? "ss" : "s");
    message_t length = {{0}, 0};
    number(&length, (uint32_t)(m.n - 16));
    memcpy(m.b + 12, length.b, 4);
    align(&m, 8);
    memcpy(m.b + m.n, body.b, body.n);
    m.n += body.n;
    return m;
}
static int bus(void) {
    const char *address = getenv("DBUS_SESSION_BUS_ADDRESS"), *run = getenv("XDG_RUNTIME_DIR");
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    size_t n = 0;
    const char *at = address ? strstr(address, "unix:path=") : NULL;
    int is_abstract = 0;
    if (at) at += 10;
    else if (address && (at = strstr(address, "unix:abstract="))) { at += 14; is_abstract = 1; }
    if (at) {
        n = strcspn(at, ",;");
        if (n + 2 > sizeof a.sun_path) return -1;
        memcpy(a.sun_path + is_abstract, at, n);
        n += (size_t)is_abstract;
    } else {
        if (address || !run) return -1;
        n = (size_t)snprintf(a.sun_path, sizeof a.sun_path, "%s/bus", run);
        if (n + 1 > sizeof a.sun_path) return -1;
    }
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return -1;
    if (connect(s, (struct sockaddr *)&a, (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + !is_abstract)) == 0)
        return s;
    close(s);
    return -1;
}
static long now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}
/* At least `want` bytes in b, which has `have`. */
static int receive(int s, unsigned char *b, size_t room, size_t *have, size_t want, long until) {
    while (*have < want) {
        long left = until - now_ms();
        struct pollfd p = {s, POLLIN, 0};
        if (want > room || left <= 0 || poll(&p, 1, (int)left) <= 0) return 0;
        ssize_t n = read(s, b + *have, room - *have);
        if (n <= 0) return 0;
        *have += (size_t)n;
    }
    return 1;
}
static int portal(void) {
    enum { READ = 2 };
    static const char *const key[2] = {"org.freedesktop.appearance", "color-scheme"};
    unsigned char in[8192];
    char id[32], hex[2 * sizeof id + 1] = {0}, hello[128];
    size_t have = 0;
    int answer = 0, s = bus();
    if (s < 0) return 0;
    long until = now_ms() + PATIENCE;
    snprintf(id, sizeof id, "%lu", (unsigned long)getuid());
    for (size_t i = 0; id[i]; ++i) snprintf(hex + 2 * i, 3, "%02x", (unsigned char)id[i]);
    int n = snprintf(hello, sizeof hello, "%cAUTH EXTERNAL %s\r\n", 0, hex);
    if (send(s, hello, (size_t)n, MSG_NOSIGNAL) != n) goto end;
    do if (!receive(s, in, sizeof in, &have, have + 1, until)) goto end;
    while (in[have - 1] != '\n');
    if (have < 3 || memcmp(in, "OK ", 3) != 0) goto end;
    message_t m = {{0}, 0}, part;
    memcpy(m.b, "BEGIN\r\n", 7);
    m.n = 7;
    part = call(1, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello", 0, NULL);
    memcpy(m.b + m.n, part.b, part.n); m.n += part.n;
    part = call(READ, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                "org.freedesktop.portal.Settings", "Read", 2, key);
    memcpy(m.b + m.n, part.b, part.n); m.n += part.n;
    if (send(s, m.b, m.n, MSG_NOSIGNAL) != (ssize_t)m.n) goto end;
    have = 0;
    for (;;) {
        if (!receive(s, in, sizeof in, &have, 16, until) || in[0] != 'l') goto end;
        uint32_t body = number_at(in + 4), fields = number_at(in + 12);
        if (body > sizeof in || fields > sizeof in) goto end;
        size_t head = (16 + fields + 7) / 8 * 8, whole = head + body;
        if (!receive(s, in, sizeof in, &have, whole, until)) goto end;
        /* The answer names our call in field 5, of type u. */
        for (size_t at = 16; at + 8 <= 16 + fields;) {
            if (in[at] == 5 && in[at + 2] == 'u') {
                if (number_at(in + at + 4) != READ) break;
                /* A variant in a variant: 1 v 0, 1 u 0, then the number. */
                if (in[1] == 2 && body >= 12 && in[head + 4] == 'u') answer = (int)number_at(in + head + 8);
                goto end;
            }
            size_t length = in[at + 2] == 'g' ? 4 + 1 + in[at + 4] + 1u : 4 + 4;
            if (in[at + 2] == 's' || in[at + 2] == 'o') length += number_at(in + at + 4) + 1;
            if (length > fields) goto end;
            at = (at + length + 7) / 8 * 8;
        }
        have -= whole;
        memmove(in, in + whole, have);
    }
end:
    close(s);
    return answer == 1 || answer == 2 ? answer : 0;
}
static int has_dark(const char *name) {
    char lower[1024];
    size_t n = strlen(name);
    if (n >= sizeof lower) n = sizeof lower - 1;
    for (size_t i = 0; i < n; ++i) lower[i] = (char)tolower((unsigned char)name[i]);
    lower[n] = 0;
    return strstr(lower, "dark") != NULL;
}
int fortui_system_appearance(void) {
    int value = portal();
    if (value) return value;
    const char *gtk = getenv("GTK_THEME");
    if (gtk && *gtk) return has_dark(gtk) ? 1 : 2;
    const char *base = getenv("XDG_CONFIG_HOME"), *home = getenv("HOME");
    char dir[2048], path[2300], line[2048];
    if (base && *base) snprintf(dir, sizeof dir, "%s", base);
    else if (home) snprintf(dir, sizeof dir, "%s/.config", home);
    else return 0;
    snprintf(path, sizeof path, "%s/gtk-3.0/settings.ini", dir);
    FILE *f = fopen(path, "r");
    int named = 0;
    if (f) {
        while (fgets(line, sizeof line, f)) {
            if (strstr(line, "gtk-application-prefer-dark-theme") &&
                (strstr(line, "=1") || strstr(line, "=true") || strstr(line, "= true"))) {
                fclose(f); return 1;
            }
            if (strstr(line, "gtk-theme-name")) named = has_dark(line) ? 1 : 2;
        }
        fclose(f);
        if (named) return named;
    }
    snprintf(path, sizeof path, "%s/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml", dir);
    f = fopen(path, "r");
    if (f) {
        while (fgets(line, sizeof line, f)) {
            if (strstr(line, "name=\"ThemeName\"")) {
                value = has_dark(line) ? 1 : 2; break;
            }
        }
        fclose(f);
    }
    return value;
}
#endif
