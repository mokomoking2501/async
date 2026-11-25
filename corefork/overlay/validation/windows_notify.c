#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <stdint.h>

int32_t moonbit_corefork_rt_attach(void);
void moonbit_corefork_rt_detach(void);
void moonbit_corefork_rt_notify(void);
void moonbit_corefork_rt_notify_from_isr(void);
void async_rt_notify_from_isr(void);
void afate_async_poll_notify(void);
int32_t afate_async_poll_wait(int32_t timeout);

static DWORD WINAPI wait_for_notification(void *started) {
  if (!moonbit_corefork_rt_attach() || !SetEvent(started)) {
    return 1;
  }
  int32_t result = afate_async_poll_wait(-1);
  moonbit_corefork_rt_detach();
  return (DWORD)result;
}

static int check_notification(void (*notify)(void)) {
  HANDLE started = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (started == NULL) {
    return 1;
  }
  HANDLE thread = CreateThread(NULL, 0, wait_for_notification, started, 0, NULL);
  if (thread == NULL) {
    CloseHandle(started);
    return 1;
  }
  /* 先观察无限等待尚未返回，再从另一线程发送通知。 */
  int result = 1;
  if (WaitForSingleObject(started, 5000) == WAIT_OBJECT_0 &&
      WaitForSingleObject(thread, 50) == WAIT_TIMEOUT) {
    notify();
    DWORD status = 1;
    if (WaitForSingleObject(thread, 5000) == WAIT_OBJECT_0 &&
        GetExitCodeThread(thread, &status) && status == 0) {
      result = 0;
    }
  }
  CloseHandle(thread);
  CloseHandle(started);
  return result;
}

int main(void) {
  if (check_notification(moonbit_corefork_rt_notify) != 0) {
    return 1;
  }
  puts("线程通知：无限等待返回");
  if (check_notification(async_rt_notify_from_isr) != 0) {
    return 2;
  }
  puts("旧 ISR 兼容入口的线程模拟：无限等待返回");
  if (check_notification(moonbit_corefork_rt_notify_from_isr) != 0) {
    return 3;
  }
  puts("分叉 ISR 入口的线程模拟：无限等待返回");
  if (check_notification(afate_async_poll_notify) != 0) {
    return 4;
  }
  puts("async_poll C 入口：无限等待返回");
  return 0;
}
