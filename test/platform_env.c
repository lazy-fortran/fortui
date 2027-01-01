#ifdef _WIN32
#include <stdlib.h>
int fortui_test_setenv(const char *name, const char *value, int overwrite) {
    if (!overwrite && getenv(name)) return 0;
    return _putenv_s(name, value);
}
int fortui_test_unsetenv(const char *name) { return _putenv_s(name, ""); }
#endif

/* Sleeps for `ms`, and on macOS takes what the system tells, as a window's event loop does. */
#ifdef __APPLE__
#include <dlfcn.h>
#include <unistd.h>
void test_rest(int ms) {
    int (*run)(void *, double, int) = dlsym(RTLD_DEFAULT, "CFRunLoopRunInMode");
    void **mode = dlsym(RTLD_DEFAULT, "kCFRunLoopDefaultMode");
    if (run && mode) run(*mode, ms / 1000.0, 0);
    usleep((unsigned)ms * 1000); /* a loop without a source returns at once */
}
#elif defined(_WIN32)
#include <windows.h>
void test_rest(int ms) { Sleep((DWORD)ms); }
#else
#include <unistd.h>
void test_rest(int ms) { usleep((unsigned)ms * 1000); }
#endif
