/* The desktop owns appearance schedules. Unknown preferences mean light. */
#ifdef __linux__
#define _GNU_SOURCE /* memmem */
#endif
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <ctype.h>
#if defined(_WIN32) || defined(__APPLE__)
#include <stdatomic.h>
static atomic_int look = -1, is_watched;
static void (*wake_loop)(void);
static int asked(void);
int fortui_system_appearance(void) {
    int value = atomic_load(&look);
    if (value >= 0 && atomic_load(&is_watched)) return value;
    value = asked();
    atomic_store(&look, value);
    return value;
}
static void ask_again(void) {
    int value = asked();
    if (atomic_exchange(&look, value) != value) wake_loop();
}
#endif
#ifdef _WIN32
#include <windows.h>
static const wchar_t place[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
static FARPROC registry(const char *name) {
    static HMODULE lib;
    if (!lib) lib = LoadLibraryW(L"advapi32.dll");
    return lib ? GetProcAddress(lib, name) : NULL;
}
static int asked(void) {
    typedef LSTATUS (WINAPI *read_t)(HKEY,LPCWSTR,LPCWSTR,DWORD,LPDWORD,PVOID,LPDWORD);
    read_t read = (read_t)registry("RegGetValueW");
    DWORD light = 1, size = sizeof light;
    LONG rc = read ? read(HKEY_CURRENT_USER, place, L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size) : -1;
    return rc == ERROR_SUCCESS ? (light ? 2 : 1) : 0;
}
static DWORD WINAPI watch(LPVOID key) {
    typedef LSTATUS (WINAPI *notify_t)(HKEY,WINBOOL,DWORD,HANDLE,WINBOOL);
    notify_t notify = (notify_t)registry("RegNotifyChangeKeyValue");
    HANDLE changed = CreateEventW(NULL, FALSE, FALSE, NULL);
    /* Listen first, then ask: a change in between is not lost. */
    while (notify && changed && notify(key, FALSE, REG_NOTIFY_CHANGE_LAST_SET, changed, TRUE) == ERROR_SUCCESS) {
        ask_again();
        WaitForSingleObject(changed, INFINITE);
    }
    atomic_store(&is_watched, 0); /* the event loop asks again */
    return 0;
}
int fortui_appearance_watch(void (*wake)(void)) {
    static int is_started;
    typedef LSTATUS (WINAPI *open_t)(HKEY,LPCWSTR,DWORD,REGSAM,PHKEY);
    if (!is_started && wake) {
        open_t open = (open_t)registry("RegOpenKeyExW");
        HKEY key;
        is_started = 1;
        wake_loop = wake;
        if (open && open(HKEY_CURRENT_USER, place, 0, KEY_NOTIFY, &key) == ERROR_SUCCESS) {
            atomic_store(&is_watched, 1);
            HANDLE thread = CreateThread(NULL, 0, watch, key, 0, NULL);
            if (thread) CloseHandle(thread);
            else atomic_store(&is_watched, 0);
        }
    }
    return atomic_load(&is_watched);
}
#elif defined(__APPLE__)
#include <dlfcn.h>
static void *(*class_named)(const char *), *(*selector)(const char *), *message;
static void *defaults, *key;
static int is_ready(void) {
    if (defaults) return 1;
    if (!dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_LAZY)) return 0;
    class_named = dlsym(RTLD_DEFAULT, "objc_getClass");
    selector = dlsym(RTLD_DEFAULT, "sel_registerName");
    message = dlsym(RTLD_DEFAULT, "objc_msgSend");
    if (!class_named || !selector || !message) return 0;
    void *name = ((void *(*)(void *, void *, const char *))message)(class_named("NSString"),
        selector("stringWithUTF8String:"), "AppleInterfaceStyle");
    key = ((void *(*)(void *, void *))message)(name, selector("retain"));
    defaults = ((void *(*)(void *, void *))message)(class_named("NSUserDefaults"), selector("standardUserDefaults"));
    return defaults != NULL;
}
static int asked(void) {
    if (!is_ready()) return 0;
    void *value = ((void *(*)(void *, void *, void *))message)(defaults, selector("stringForKey:"), key);
    const char *name = value ? ((const char *(*)(void *, void *))message)(value, selector("UTF8String")) : NULL;
    return name && strcmp(name, "Dark") == 0 ? 1 : 2;
}
static void changed(void *self, void *sel, void *path, void *object, void *change, void *context) {
    (void)self; (void)sel; (void)path; (void)object; (void)change; (void)context;
    ask_again();
}
int fortui_appearance_watch(void (*wake)(void)) {
    static int is_started;
    if (!is_started && wake && is_ready()) {
        void *(*allocate)(void *, const char *, size_t) = dlsym(RTLD_DEFAULT, "objc_allocateClassPair");
        void (*enlist)(void *) = dlsym(RTLD_DEFAULT, "objc_registerClassPair");
        signed char (*add)(void *, void *, void *, const char *) = dlsym(RTLD_DEFAULT, "class_addMethod");
        void *listener = allocate(class_named("NSObject"), "FortuiAppearance", 0);
        is_started = 1;
        if (!listener) return 0;
        wake_loop = wake;
        add(listener, selector("observeValueForKeyPath:ofObject:change:context:"), (void *)changed, "v@:@@@^v");
        enlist(listener);
        listener = ((void *(*)(void *, void *))message)(listener, selector("new"));
        ((void (*)(void *, void *, void *, void *, unsigned long, void *))message)(defaults,
            selector("addObserver:forKeyPath:options:context:"), listener, key, 0, NULL);
        atomic_store(&is_watched, 1);
        ask_again(); /* it may have changed before anybody listened */
    }
    return atomic_load(&is_watched);
}
#elif defined(__EMSCRIPTEN__)
/* Implemented by the browser host's matchMedia query. */
#else
#include <unistd.h>
#include <stdint.h>
#include <stddef.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>
#include <sys/socket.h>
#include <sys/un.h>
#ifdef __linux__
#include <sys/inotify.h>
#endif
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
/* Connects, says who we are and sends `first`, which comes before any answer. */
static int session(long until, const message_t *first) {
    unsigned char in[256];
    char id[32], hex[2 * sizeof id + 1] = {0}, hello[128];
    size_t have = 0;
    int s = bus();
    if (s < 0) return -1;
    snprintf(id, sizeof id, "%lu", (unsigned long)getuid());
    for (size_t i = 0; id[i]; ++i) snprintf(hex + 2 * i, 3, "%02x", (unsigned char)id[i]);
    int n = snprintf(hello, sizeof hello, "%cAUTH EXTERNAL %s\r\n", 0, hex);
    if (send(s, hello, (size_t)n, MSG_NOSIGNAL) != n) goto fail;
    do if (!receive(s, in, sizeof in, &have, have + 1, until)) goto fail;
    while (in[have - 1] != '\n');
    if (have < 3 || memcmp(in, "OK ", 3) != 0) goto fail;
    message_t m = {{0}, 0}, part;
    memcpy(m.b, "BEGIN\r\n", 7);
    m.n = 7;
    part = call(1, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello", 0, NULL);
    memcpy(m.b + m.n, part.b, part.n); m.n += part.n;
    memcpy(m.b + m.n, first->b, first->n); m.n += first->n;
    if (send(s, m.b, m.n, MSG_NOSIGNAL) == (ssize_t)m.n) return s;
fail:
    close(s);
    return -1;
}
static int portal(void) {
    enum { READ = 2 };
    static const char *const key[2] = {"org.freedesktop.appearance", "color-scheme"};
    unsigned char in[8192];
    size_t have = 0;
    long until = now_ms() + PATIENCE;
    message_t ask = call(READ, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                         "org.freedesktop.portal.Settings", "Read", 2, key);
    int answer = 0, s = session(until, &ask);
    if (s < 0) return 0;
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
static int asked(void) {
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
static atomic_int look = -1, is_watched;
int fortui_system_appearance(void) {
    int value = atomic_load(&look);
    if (value >= 0 && atomic_load(&is_watched)) return value;
    value = asked();
    atomic_store(&look, value);
    return value;
}
#ifdef __linux__
/* Sleeps until the portal or the settings files that `asked` reads tell of a
 * change. So nobody asks while nothing changes, and no answer is waited for
 * between a key and its picture. */
static void (*wake_loop)(void);
static int drain(int fd, const char *word) {
    char b[8192];
    ssize_t n = read(fd, b, sizeof b);
    if (n <= 0) return -1;
    return !word || memmem(b, (size_t)n, word, strlen(word)) != NULL;
}
static int watch_files(void) {
    static const char *const sub[] = {"gtk-3.0", "xfce4/xfconf/xfce-perchannel-xml"};
    const char *base = getenv("XDG_CONFIG_HOME"), *home = getenv("HOME");
    char path[2300];
    int fd = inotify_init1(IN_CLOEXEC), n = 0;
    if (fd < 0) return -1;
    for (int i = 0; i < 2; ++i) {
        if (base && *base) snprintf(path, sizeof path, "%s/%s", base, sub[i]);
        else if (home) snprintf(path, sizeof path, "%s/.config/%s", home, sub[i]);
        else break;
        n += inotify_add_watch(fd, path, IN_CLOSE_WRITE | IN_MOVED_TO) >= 0;
    }
    if (n) return fd;
    close(fd);
    return -1;
}
static void *watch(void *nothing) {
    static const char *const rule[1] = {
        "type='signal',interface='org.freedesktop.portal.Settings',member='SettingChanged'"};
    message_t match = call(2, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                           "AddMatch", 1, rule);
    int bus_fd = session(now_ms() + PATIENCE, &match), files = watch_files();
    int told = 1; /* it may have changed before anybody listened */
    (void)nothing;
    while (bus_fd >= 0 || files >= 0) {
        if (told) {
            int value = asked();
            if (atomic_exchange(&look, value) != value) wake_loop();
        }
        struct pollfd p[2] = {{bus_fd, POLLIN, 0}, {files, POLLIN, 0}};
        told = 0;
        if (poll(p, 2, -1) < 0) continue;
        if (p[0].revents) {
            int n = drain(bus_fd, "SettingChanged");
            if (n < 0) { close(bus_fd); bus_fd = -1; }
            told |= n > 0;
        }
        if (p[1].revents) {
            int n = drain(files, NULL);
            if (n < 0) { close(files); files = -1; }
            told |= n > 0;
        }
    }
    atomic_store(&is_watched, 0); /* nobody tells of changes here: the event loop asks again */
    return NULL;
}
/* 1 while changes are told: `wake` is called after one. */
int fortui_appearance_watch(void (*wake)(void)) {
    static int is_started;
    pthread_t thread;
    if (!is_started && wake) {
        is_started = 1;
        wake_loop = wake;
        atomic_store(&is_watched, 1);
        if (pthread_create(&thread, NULL, watch, NULL) == 0) pthread_detach(thread);
        else atomic_store(&is_watched, 0);
    }
    return atomic_load(&is_watched);
}
#else
int fortui_appearance_watch(void (*wake)(void)) { (void)wake; return 0; }
#endif
#endif
