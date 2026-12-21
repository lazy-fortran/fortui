/*
 * fortui_job.c - work on a thread of its own (POSIX and Windows).
 *
 * fortui_job_start runs work(data) on a new thread and calls wake() when it
 * returns, so the host's event loop draws a frame that takes the result.
 * Where no thread can be made (or in the browser) the work runs at once.
 * fortui_job_done says whether it returned; fortui_job_join waits for it and
 * frees the job.
 */
#include <stdatomic.h>
#include <stdlib.h>
#if defined(_WIN32)
#include <windows.h>
#elif !defined(__EMSCRIPTEN__)
#include <pthread.h>
#endif

typedef struct {
    int (*work)(void *);
    void *data;
    void (*wake)(void);
    atomic_int done;
    int threaded;
#if defined(_WIN32)
    HANDLE thread;
#elif !defined(__EMSCRIPTEN__)
    pthread_t thread;
#endif
} job;

static void finish(job *j) {
    j->work(j->data);
    atomic_store_explicit(&j->done, 1, memory_order_release);
    if (j->wake) j->wake();
}

#if defined(_WIN32)
static DWORD WINAPI run(LPVOID p) {
    finish(p);
    return 0;
}
#elif !defined(__EMSCRIPTEN__)
static void *run(void *p) {
    finish(p);
    return NULL;
}
#endif

void *fortui_job_start(int (*work)(void *), void *data, void (*wake)(void)) {
    job *j = calloc(1, sizeof *j);
    if (!j) return NULL;
    j->work = work;
    j->data = data;
    j->wake = wake;
    atomic_init(&j->done, 0);
#if defined(_WIN32)
    j->thread = CreateThread(NULL, 0, run, j, 0, NULL);
    j->threaded = j->thread != NULL;
#elif !defined(__EMSCRIPTEN__)
    j->threaded = pthread_create(&j->thread, NULL, run, j) == 0;
#endif
    if (!j->threaded) {
        /* the caller is drawing a frame already: no wake-up */
        j->wake = NULL;
        finish(j);
    }
    return j;
}

int fortui_job_done(void *p) {
    job *j = p;
    return j ? atomic_load_explicit(&j->done, memory_order_acquire) : 1;
}

void fortui_job_join(void *p) {
    job *j = p;
    if (!j) return;
    if (j->threaded) {
#if defined(_WIN32)
        WaitForSingleObject(j->thread, INFINITE);
        CloseHandle(j->thread);
#elif !defined(__EMSCRIPTEN__)
        pthread_join(j->thread, NULL);
#endif
    }
    free(j);
}
