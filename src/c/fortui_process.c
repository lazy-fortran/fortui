/*
 * fortui_process.c - programs run as asynchronous requests (POSIX).
 *
 * posix_spawn starts the program in its own session with pipes for
 * standard input, output and error; it is safe in a threaded process, unlike
 * code after fork. A thread per program writes its input, collects both
 * outputs into growing buffers, reaps it and calls wake() whenever there is
 * something new, so the host's event loop draws a frame. The host takes the
 * bytes with fortui_process_take and the status with fortui_process_status.
 * fortui_process_run_attached runs a program on the caller's terminal (an
 * editor) and waits for it.
 */
#ifndef _WIN32
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

typedef struct {
    char *data;
    size_t len, cap, taken;
} bytes_t;

typedef struct {
    pid_t pid;
    int in, out, err;
    char *input;
    size_t ninput;
    void (*wake)(void);
    pthread_t thread;
    pthread_mutex_t lock;
    bytes_t streams[2];
    int status; /* -1 while running */
    int joined;
} process_t;

static int cloexec_pipe(int fds[2]) {
    if (pipe(fds) != 0) return -1;
    fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    fcntl(fds[1], F_SETFD, FD_CLOEXEC);
    return 0;
}

static int append(bytes_t *b, const char *src, size_t n) {
    if (b->len + n > b->cap) {
        size_t cap = b->cap ? b->cap : 4096;
        char *grown;
        while (cap < b->len + n) cap *= 2;
        grown = realloc(b->data, cap);
        if (!grown) return -1;
        b->data = grown;
        b->cap = cap;
    }
    memcpy(b->data + b->len, src, n);
    b->len += n;
    return 0;
}

static void *run(void *arg) {
    process_t *p = arg;
    struct pollfd fds[3];
    size_t written = 0;
    char buf[65536];
    int open_outputs = 2, status = 0;
    sigset_t pipe_signal;

    /* A program that stops reading its input makes write fail with EPIPE
     * here instead of signalling the host. */
    sigemptyset(&pipe_signal);
    sigaddset(&pipe_signal, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &pipe_signal, NULL);

    while (open_outputs > 0 || p->in >= 0) {
        int n = 0, k, got = 0;
        int out_at = -1, err_at = -1, in_at = -1;
        if (p->out >= 0) { fds[n].fd = p->out; fds[n].events = POLLIN; out_at = n++; }
        if (p->err >= 0) { fds[n].fd = p->err; fds[n].events = POLLIN; err_at = n++; }
        if (p->in >= 0) { fds[n].fd = p->in; fds[n].events = POLLOUT; in_at = n++; }
        if (poll(fds, (nfds_t)n, -1) < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (in_at >= 0 && fds[in_at].revents) {
            ssize_t w = 0;
            if (fds[in_at].revents & POLLOUT)
                w = write(p->in, p->input + written, p->ninput - written);
            if (w > 0) written += (size_t)w;
            if (w < 0 && errno != EINTR && errno != EAGAIN) written = p->ninput;
            if (written >= p->ninput || (fds[in_at].revents & (POLLERR | POLLHUP))) {
                close(p->in);
                p->in = -1;
            }
        }
        for (k = 0; k < 2; k++) {
            int at = k == 0 ? out_at : err_at;
            int *fd = k == 0 ? &p->out : &p->err;
            ssize_t r;
            if (at < 0 || !fds[at].revents) continue;
            r = read(*fd, buf, sizeof buf);
            if (r > 0) {
                pthread_mutex_lock(&p->lock);
                append(&p->streams[k], buf, (size_t)r);
                pthread_mutex_unlock(&p->lock);
                got = 1;
            } else if (r == 0 || (errno != EINTR && errno != EAGAIN)) {
                close(*fd);
                *fd = -1;
                open_outputs--;
            }
        }
        if (got && p->wake) p->wake();
    }
    while (waitpid(p->pid, &status, 0) < 0 && errno == EINTR) {}
    pthread_mutex_lock(&p->lock);
    p->status = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    pthread_mutex_unlock(&p->lock);
    if (p->wake) p->wake();
    return NULL;
}

static char **split_args(const char *args, int nargs) {
    char **argv = calloc((size_t)nargs + 1, sizeof(char *));
    const char *at = args;
    if (!argv) return NULL;
    for (int i = 0; i < nargs; i++) {
        argv[i] = (char *)at;
        at += strlen(at) + 1;
    }
    return argv;
}

/* Start `args` (nargs strings, each ended by a NUL) in `cwd` (empty:
 * inherited) with `input` on its standard input (ninput < 0: /dev/null).
 * The handle, or NULL with the reason in errno. */
void *fortui_process_start(const char *args, int nargs, const char *cwd, const char *input,
                           long ninput, void (*wake)(void)) {
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    int in[2] = {-1, -1}, out[2] = {-1, -1}, err[2] = {-1, -1}, rc;
    char **argv;
    process_t *p;
    sigset_t defaults;

    if (nargs < 1) {
        errno = EINVAL;
        return NULL;
    }
    p = calloc(1, sizeof *p);
    argv = split_args(args, nargs);
    if (!p || !argv || cloexec_pipe(out) || cloexec_pipe(err) ||
        (ninput >= 0 && cloexec_pipe(in))) {
        rc = errno;
        goto fail;
    }
    posix_spawn_file_actions_init(&actions);
    if (ninput >= 0)
        posix_spawn_file_actions_adddup2(&actions, in[0], 0);
    else
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, out[1], 1);
    posix_spawn_file_actions_adddup2(&actions, err[1], 2);
    if (cwd && cwd[0]) posix_spawn_file_actions_addchdir_np(&actions, cwd);
    posix_spawnattr_init(&attr);
    /* Its own session: no controlling terminal, so a password prompt (ssh
     * under git) fails instead of stopping on the host's terminal, and its own
     * group, so that cancelling also ends its children; default signal
     * handling, whatever the host changed. */
    sigfillset(&defaults);
    sigdelset(&defaults, SIGKILL);
    sigdelset(&defaults, SIGSTOP);
    posix_spawnattr_setsigdefault(&attr, &defaults);
    sigemptyset(&defaults);
    posix_spawnattr_setsigmask(&attr, &defaults);
#ifdef POSIX_SPAWN_SETSID
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGDEF |
                                        POSIX_SPAWN_SETSIGMASK);
#else
    posix_spawnattr_setpgroup(&attr, 0);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF |
                                        POSIX_SPAWN_SETSIGMASK);
#endif
    rc = posix_spawnp(&p->pid, argv[0], &actions, &attr, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    if (rc != 0) goto fail;
    close(out[1]);
    close(err[1]);
    p->out = out[0];
    p->err = err[0];
    p->in = -1;
    if (ninput >= 0) {
        close(in[0]);
        p->in = in[1];
        fcntl(p->in, F_SETFL, fcntl(p->in, F_GETFL) | O_NONBLOCK);
        p->input = malloc(ninput > 0 ? (size_t)ninput : 1);
        if (ninput > 0) memcpy(p->input, input, (size_t)ninput);
        p->ninput = (size_t)ninput;
    }
    p->wake = wake;
    p->status = -1;
    pthread_mutex_init(&p->lock, NULL);
    free(argv);
    if (pthread_create(&p->thread, NULL, run, p) != 0) {
        kill(-p->pid, SIGKILL);
        waitpid(p->pid, NULL, 0);
        rc = EAGAIN;
        if (p->in >= 0) close(p->in);
        close(p->out);
        close(p->err);
        free(p->input);
        free(p);
        errno = rc;
        return NULL;
    }
    return p;
fail:
    for (int k = 0; k < 2; k++) {
        if (in[k] >= 0) close(in[k]);
        if (out[k] >= 0) close(out[k]);
        if (err[k] >= 0) close(err[k]);
    }
    free(argv);
    free(p);
    errno = rc;
    return NULL;
}

/* Exit status (128 + signal when killed), or -1 while it runs. */
int fortui_process_status(void *handle) {
    process_t *p = handle;
    int status;
    pthread_mutex_lock(&p->lock);
    status = p->status;
    pthread_mutex_unlock(&p->lock);
    return status;
}

/* Copy up to cap bytes of output (stream 1) or errors (2) that arrived since
 * the last call; the number copied. */
long fortui_process_take(void *handle, int stream, char *dst, long cap) {
    process_t *p = handle;
    bytes_t *b = &p->streams[stream == 2 ? 1 : 0];
    size_t n;
    pthread_mutex_lock(&p->lock);
    n = b->len - b->taken;
    if (n > (size_t)cap) n = (size_t)cap;
    memcpy(dst, b->data + b->taken, n);
    b->taken += n;
    pthread_mutex_unlock(&p->lock);
    return (long)n;
}

/* Bytes of a stream not yet taken. */
long fortui_process_pending(void *handle, int stream) {
    process_t *p = handle;
    bytes_t *b = &p->streams[stream == 2 ? 1 : 0];
    long n;
    pthread_mutex_lock(&p->lock);
    n = (long)(b->len - b->taken);
    pthread_mutex_unlock(&p->lock);
    return n;
}

/* End the program and its children (SIGTERM to its group). */
void fortui_process_cancel(void *handle) {
    process_t *p = handle;
    if (fortui_process_status(p) < 0) kill(-p->pid, SIGTERM);
}

/* Wait until the program ended and its output is collected. */
void fortui_process_join(void *handle) {
    process_t *p = handle;
    if (p->joined) return;
    pthread_join(p->thread, NULL);
    p->joined = 1;
}

/* Wait for the program to end and release the handle. */
void fortui_process_free(void *handle) {
    process_t *p = handle;
    if (!p) return;
    fortui_process_join(p);
    pthread_mutex_destroy(&p->lock);
    free(p->streams[0].data);
    free(p->streams[1].data);
    free(p->input);
    free(p);
}

/* Run `args` on the caller's terminal and wait: its exit status, 127 when it
 * could not start, -1 on failure. */
int fortui_process_run_attached(const char *args, int nargs, const char *cwd) {
    posix_spawn_file_actions_t actions;
    char **argv = split_args(args, nargs);
    pid_t pid;
    int status = 0, rc;
    if (!argv || nargs < 1) {
        free(argv);
        return -1;
    }
    posix_spawn_file_actions_init(&actions);
    if (cwd && cwd[0]) posix_spawn_file_actions_addchdir_np(&actions, cwd);
    rc = posix_spawnp(&pid, argv[0], &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    free(argv);
    if (rc != 0) return 127;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
#else
#include <stddef.h>
void *fortui_process_start(const char *args, int nargs, const char *cwd, const char *input,
                           long ninput, void (*wake)(void)) {
    (void)args; (void)nargs; (void)cwd; (void)input; (void)ninput; (void)wake;
    return NULL;
}
int fortui_process_status(void *handle) { (void)handle; return 127; }
long fortui_process_take(void *handle, int stream, char *dst, long cap) {
    (void)handle; (void)stream; (void)dst; (void)cap; return 0;
}
long fortui_process_pending(void *handle, int stream) { (void)handle; (void)stream; return 0; }
void fortui_process_cancel(void *handle) { (void)handle; }
void fortui_process_join(void *handle) { (void)handle; }
void fortui_process_free(void *handle) { (void)handle; }
int fortui_process_run_attached(const char *args, int nargs, const char *cwd) {
    (void)args; (void)nargs; (void)cwd; return -1;
}
#endif
