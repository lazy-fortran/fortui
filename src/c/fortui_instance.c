/* One running instance per application and display: a later start hands its
   files to the running one over a local socket and ends. */
#if defined(_WIN32) || defined(__EMSCRIPTEN__)
int fui_instance_send(const char *socket_path, const char *message) {
    (void)socket_path; (void)message; return 1;
}
int fui_instance_listen(const char *socket_path) { (void)socket_path; return -1; }
void fui_instance_set_waker(void (*fn)(void)) { (void)fn; }
int fui_instance_pop(char *out, int capacity) { (void)out; (void)capacity; return 0; }
int fui_absolute_path(const char *path, char *out, int capacity) {
    (void)path; (void)out; (void)capacity; return 0;
}
int fui_executable_path(char *out, int capacity) { (void)out; (void)capacity; return 0; }
#else
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#define QUEUE 64
static char *queue[QUEUE];
static int head, tail;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static void (*waker)(void);
static int listener = -1;

static int address(const char *path, struct sockaddr_un *a) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    if (strlen(path) >= sizeof a->sun_path) return -1;
    strcpy(a->sun_path, path);
    return 0;
}

/* 0 delivered, 1 nobody listens, -1 failure. */
int fui_instance_send(const char *socket_path, const char *message) {
    struct sockaddr_un a;
    if (address(socket_path, &a) != 0) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (connect(fd, (struct sockaddr *)&a, sizeof a) != 0) {
        int e = errno;
        close(fd);
        return (e == ECONNREFUSED || e == ENOENT) ? 1 : -1;
    }
    size_t n = strlen(message), done = 0;
    while (done < n) {
        ssize_t k = write(fd, message + done, n - done);
        if (k <= 0) { close(fd); return -1; }
        done += (size_t)k;
    }
    close(fd);
    return 0;
}

static void push(const char *path, size_t n) {
    if (n == 0) return;
    char *copy = malloc(n + 1);
    if (!copy) return;
    memcpy(copy, path, n);
    copy[n] = 0;
    pthread_mutex_lock(&lock);
    int next = (tail + 1) % QUEUE;
    if (next != head) { queue[tail] = copy; tail = next; copy = NULL; }
    pthread_mutex_unlock(&lock);
    free(copy);
}

static void *serve(void *arg) {
    (void)arg;
    for (;;) {
        int fd = accept(listener, NULL, NULL);
        if (fd < 0) { if (errno == EINTR) continue; return NULL; }
        char *text = NULL;
        size_t len = 0, cap = 0;
        char buf[4096];
        ssize_t k;
        while ((k = read(fd, buf, sizeof buf)) > 0 && len < (1u << 20)) {
            if (len + (size_t)k + 1 > cap) {
                cap = 2 * (len + (size_t)k + 1);
                char *more = realloc(text, cap);
                if (!more) break;
                text = more;
            }
            memcpy(text + len, buf, (size_t)k);
            len += (size_t)k;
        }
        close(fd);
        size_t start = 0;
        for (size_t i = 0; i <= len && text; ++i) {
            if (i == len || text[i] == '\n') { push(text + start, i - start); start = i + 1; }
        }
        free(text);
        if (waker) waker();
    }
}

/* Listen on `socket_path` (a stale socket is replaced): 0, else -1. */
int fui_instance_listen(const char *socket_path) {
    struct sockaddr_un a;
    if (listener >= 0) return 0;
    if (address(socket_path, &a) != 0) return -1;
    unlink(socket_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    mode_t old = umask(077);
    int ok = bind(fd, (struct sockaddr *)&a, sizeof a) == 0 && listen(fd, 8) == 0;
    umask(old);
    if (!ok) { close(fd); return -1; }
    listener = fd;
    pthread_t t;
    if (pthread_create(&t, NULL, serve, NULL) != 0) { close(fd); listener = -1; return -1; }
    pthread_detach(t);
    return 0;
}

void fui_instance_set_waker(void (*fn)(void)) { waker = fn; }

/* The next path a later start handed over: its length (0: none). */
int fui_instance_pop(char *out, int capacity) {
    pthread_mutex_lock(&lock);
    if (head == tail) { pthread_mutex_unlock(&lock); return 0; }
    char *s = queue[head];
    queue[head] = NULL;
    head = (head + 1) % QUEUE;
    pthread_mutex_unlock(&lock);
    int n = (int)strlen(s);
    if (capacity > n) memcpy(out, s, (size_t)n + 1);
    else if (capacity > 0) { memcpy(out, s, (size_t)capacity - 1); out[capacity - 1] = 0; }
    free(s);
    return n;
}

/* `path` made absolute and resolved: its length, 0 when it does not exist. */
int fui_absolute_path(const char *path, char *out, int capacity) {
    char buf[PATH_MAX];
    if (!realpath(path, buf)) return 0;
    int n = (int)strlen(buf);
    if (capacity > n) memcpy(out, buf, (size_t)n + 1);
    return n;
}
/* The running program's file: its length, 0 when unknown. */
int fui_executable_path(char *out, int capacity) {
    char buf[PATH_MAX], real[PATH_MAX];
#ifdef __APPLE__
    uint32_t size = sizeof buf;
    if (_NSGetExecutablePath(buf, &size) != 0) return 0;
#else
    ssize_t k = readlink("/proc/self/exe", buf, sizeof buf - 1);
    if (k <= 0) return 0;
    buf[k] = 0;
#endif
    if (!realpath(buf, real)) return 0;
    int n = (int)strlen(real);
    if (capacity > n) memcpy(out, real, (size_t)n + 1);
    return n;
}
#endif
