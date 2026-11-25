#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include <moonbit.h>
#include <stdint.h>

typedef void (*NotifyCallback)(void);

/* 测试串行创建线程，启动之前写入，线程结束后才允许复用。 */
static int32_t delay_ms;
static NotifyCallback notify_callback;

#ifdef _WIN32
#include <windows.h>

static HANDLE thread_handle;
static volatile LONG sent;

static DWORD WINAPI notify_thread(LPVOID unused) {
  (void)unused;
  Sleep((DWORD)delay_ms);
  InterlockedExchange(&sent, 1);
  notify_callback();
  return 0;
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_test_start(int32_t delay, NotifyCallback notify) {
  delay_ms = delay;
  notify_callback = notify;
  InterlockedExchange(&sent, 0);
  thread_handle = CreateThread(NULL, 0, notify_thread, NULL, 0, NULL);
  return thread_handle ? 0 : (int32_t)GetLastError();
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_test_sent(void) {
  return (int32_t)InterlockedCompareExchange(&sent, 0, 0);
}

MOONBIT_FFI_EXPORT void afate_async_poll_test_join(void) {
  WaitForSingleObject(thread_handle, INFINITE);
  CloseHandle(thread_handle);
}

#else
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>

static pthread_t thread_handle;
static atomic_int sent;

static void *notify_thread(void *unused) {
  (void)unused;
  struct timespec delay = { delay_ms / 1000, (delay_ms % 1000) * 1000000L };
  while (nanosleep(&delay, &delay) < 0 && errno == EINTR) {}
  atomic_store(&sent, 1);
  notify_callback();
  return NULL;
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_test_start(int32_t delay, NotifyCallback notify) {
  delay_ms = delay;
  notify_callback = notify;
  atomic_store(&sent, 0);
  return pthread_create(&thread_handle, NULL, notify_thread, NULL);
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_test_sent(void) {
  return atomic_load(&sent);
}

MOONBIT_FFI_EXPORT void afate_async_poll_test_join(void) {
  pthread_join(thread_handle, NULL);
}
#endif
