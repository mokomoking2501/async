#if defined(COREFORK_RT_PORT) || defined(COREFORK_HPM6E) || \
    defined(RZN2L_FREERTOS_TARGET) || defined(ASYNC_RT_FREERTOS)
#define AFATE_ASYNC_POLL_USE_RT_PORT
#elif !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include <moonbit.h>
#include <stdint.h>

#if defined(AFATE_ASYNC_POLL_USE_RT_PORT)

extern void moonbit_corefork_rt_notify(void);
extern void moonbit_corefork_rt_wait(int32_t timeout);
extern int64_t moonbit_corefork_rt_now_ms(void);

/* 分叉调度器持有端口资源，安装可以早于端口登记。 */
MOONBIT_FFI_EXPORT int32_t afate_async_poll_open(void) { return 0; }
MOONBIT_FFI_EXPORT void afate_async_poll_close(void) {}

/* FreeRTOS 上这是任务入口，中断使用分叉的 C ISR 入口。 */
MOONBIT_FFI_EXPORT void afate_async_poll_notify(void) {
  moonbit_corefork_rt_notify();
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_wait(int32_t delay) {
  moonbit_corefork_rt_wait(delay);
  return 0;
}

MOONBIT_FFI_EXPORT int64_t afate_async_poll_now(void) {
  return moonbit_corefork_rt_now_ms();
}

#elif defined(_WIN32)
#include <windows.h>

/* 锁只保护发布和关闭。主线程在等待时不持锁。 */
static SRWLOCK wake_lock = SRWLOCK_INIT;
static HANDLE wake_event;

MOONBIT_FFI_EXPORT int32_t afate_async_poll_open(void) {
  HANDLE event = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (!event) return (int32_t)GetLastError();
  AcquireSRWLockExclusive(&wake_lock);
  wake_event = event;
  ReleaseSRWLockExclusive(&wake_lock);
  return 0;
}

MOONBIT_FFI_EXPORT void afate_async_poll_close(void) {
  AcquireSRWLockExclusive(&wake_lock);
  CloseHandle(wake_event);
  wake_event = NULL;
  ReleaseSRWLockExclusive(&wake_lock);
}

MOONBIT_FFI_EXPORT void afate_async_poll_notify(void) {
  AcquireSRWLockShared(&wake_lock);
  if (wake_event) SetEvent(wake_event);
  ReleaseSRWLockShared(&wake_lock);
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_wait(int32_t delay) {
  DWORD result = WaitForSingleObject(wake_event, delay < 0 ? INFINITE : (DWORD)delay);
  if (result == WAIT_OBJECT_0 || result == WAIT_TIMEOUT) return 0;
  return (int32_t)GetLastError();
}

MOONBIT_FFI_EXPORT int64_t afate_async_poll_now(void) {
  return (int64_t)GetTickCount64();
}

#else
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t wake_lock = PTHREAD_MUTEX_INITIALIZER;
static int wake_read = -1;
static int wake_write = -1;

MOONBIT_FFI_EXPORT int32_t afate_async_poll_open(void) {
  int ends[2];
  if (pipe(ends) < 0) return errno;
  for (int i = 0; i < 2; ++i) {
    if (fcntl(ends[i], F_SETFL, O_NONBLOCK) < 0 ||
        fcntl(ends[i], F_SETFD, FD_CLOEXEC) < 0) {
      int error = errno;
      close(ends[0]);
      close(ends[1]);
      return error;
    }
  }
  pthread_mutex_lock(&wake_lock);
  wake_read = ends[0];
  wake_write = ends[1];
  pthread_mutex_unlock(&wake_lock);
  return 0;
}

MOONBIT_FFI_EXPORT void afate_async_poll_close(void) {
  pthread_mutex_lock(&wake_lock);
  close(wake_write);
  close(wake_read);
  wake_write = -1;
  wake_read = -1;
  pthread_mutex_unlock(&wake_lock);
}

MOONBIT_FFI_EXPORT void afate_async_poll_notify(void) {
  int saved_errno = errno;
  pthread_mutex_lock(&wake_lock);
  if (wake_write >= 0) {
    const char token = 0;
    /* 管道满说明已经有未消费通知。 */
    while (write(wake_write, &token, 1) < 0 && errno == EINTR) {}
  }
  pthread_mutex_unlock(&wake_lock);
  errno = saved_errno;
}

MOONBIT_FFI_EXPORT int32_t afate_async_poll_wait(int32_t delay) {
  struct pollfd event = { wake_read, POLLIN, 0 };
  int result = poll(&event, 1, delay);
  if (result < 0) return errno == EINTR ? 0 : errno;
  if (result == 0) return 0;
  if (!(event.revents & POLLIN)) return EIO;

  /* 有界消费，持续发通知的线程不能饿死主循环。 */
  char tokens[256];
  if (read(wake_read, tokens, sizeof(tokens)) < 0 &&
      errno != EINTR && errno != EAGAIN) {
    return errno;
  }
  return 0;
}

MOONBIT_FFI_EXPORT int64_t afate_async_poll_now(void) {
  struct timespec time;
  if (clock_gettime(CLOCK_MONOTONIC, &time) != 0) abort();
  return (int64_t)time.tv_sec * 1000 + time.tv_nsec / 1000000;
}
#endif
