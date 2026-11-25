#if !defined(RZN2L_FREERTOS_TARGET) && !defined(ASYNC_RT_FREERTOS) && \
    !defined(COREFORK_HPM6E) && !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include <stdint.h>
#include "moonbit.h"

MOONBIT_FFI_EXPORT int32_t moonbit_corefork_rt_attach(void);
MOONBIT_FFI_EXPORT void moonbit_corefork_rt_detach(void);
MOONBIT_FFI_EXPORT void moonbit_corefork_rt_wait(int32_t timeout);
MOONBIT_FFI_EXPORT int64_t moonbit_corefork_rt_now_ms(void);
MOONBIT_FFI_EXPORT int32_t moonbit_corefork_rt_port_kind(void);
MOONBIT_FFI_EXPORT void moonbit_corefork_rt_notify(void);
MOONBIT_FFI_EXPORT void moonbit_corefork_rt_notify_from_isr(void);
MOONBIT_FFI_EXPORT void async_rt_notify_from_isr(void);

/* 旧驱动的弱引用由分叉端口提供强定义，沿用对应端口的中断约束。 */
void async_rt_notify_from_isr(void) { moonbit_corefork_rt_notify_from_isr(); }

#if defined(RZN2L_FREERTOS_TARGET) || defined(ASYNC_RT_FREERTOS)

#include "FreeRTOS.h"
#include "task.h"

#ifndef ASYNC_RT_NOTIFY_INDEX
#define ASYNC_RT_NOTIFY_INDEX 1
#endif

#if ASYNC_RT_NOTIFY_INDEX < 0 || ASYNC_RT_NOTIFY_INDEX >= configTASK_NOTIFICATION_ARRAY_ENTRIES
#error "ASYNC_RT_NOTIFY_INDEX outside the FreeRTOS notification array"
#endif

/* 两块目标板都在单核 FreeRTOS 实例运行循环，ISR 需满足端口的优先级约束。 */
static TaskHandle_t volatile loop_task;

int32_t moonbit_corefork_rt_attach(void) {
  TaskHandle_t current = xTaskGetCurrentTaskHandle();
  taskENTER_CRITICAL();
  if (loop_task != NULL) {
    taskEXIT_CRITICAL();
    return 0;
  }
  (void)ulTaskNotifyValueClearIndexed(current, ASYNC_RT_NOTIFY_INDEX, UINT32_MAX);
  (void)xTaskNotifyStateClearIndexed(current, ASYNC_RT_NOTIFY_INDEX);
  loop_task = current;
  taskEXIT_CRITICAL();
  return 1;
}

void moonbit_corefork_rt_detach(void) {
  taskENTER_CRITICAL();
  loop_task = NULL;
  taskEXIT_CRITICAL();
}

void moonbit_corefork_rt_notify(void) {
  /* 查找和通知必须处于同一临界区，避免向已退出的循环任务发送通知。 */
  taskENTER_CRITICAL();
  TaskHandle_t task = loop_task;
  if (task != NULL) {
    (void)xTaskNotifyGiveIndexed(task, ASYNC_RT_NOTIFY_INDEX);
  }
  taskEXIT_CRITICAL();
}

void moonbit_corefork_rt_notify_from_isr(void) {
  /* 只允许优先级不高于 configMAX_SYSCALL_INTERRUPT_PRIORITY 的中断调用。 */
  TaskHandle_t task = loop_task;
  if (task != NULL) {
    BaseType_t need_switch = pdFALSE;
    vTaskNotifyGiveIndexedFromISR(task, ASYNC_RT_NOTIFY_INDEX, &need_switch);
    portYIELD_FROM_ISR(need_switch);
  }
}

void moonbit_corefork_rt_wait(int32_t timeout) {
  TickType_t duration = portMAX_DELAY;
  if (timeout >= 0) {
    uint64_t ticks = ((uint64_t)timeout * configTICK_RATE_HZ + 999u) / 1000u;
    /* 有限等待不使用无限等待的保留值。 */
    duration = ticks >= portMAX_DELAY ? portMAX_DELAY - 1 : (TickType_t)ticks;
  }
  (void)ulTaskNotifyTakeIndexed(ASYNC_RT_NOTIFY_INDEX, pdTRUE, duration);
}

int64_t moonbit_corefork_rt_now_ms(void) {
  /* FreeRTOS 在同一临界区快照溢出计数和当前 tick。 */
  TimeOut_t state;
  vTaskSetTimeOutState(&state);
  const uint64_t tick_period = (uint64_t)(TickType_t)~(TickType_t)0 + UINT64_C(1);
  const uint64_t elapsed = (uint64_t)(UBaseType_t)state.xOverflowCount *
                               tick_period + state.xTimeOnEntering;
  return (int64_t)((elapsed / configTICK_RATE_HZ) * 1000u +
                   (elapsed % configTICK_RATE_HZ) * 1000u / configTICK_RATE_HZ);
}

int32_t moonbit_corefork_rt_port_kind(void) { return 3; }

#elif defined(COREFORK_HPM6E)

#include <stdatomic.h>
extern uint64_t moonbit_hpm_monotonic_ns(void);

static _Atomic int32_t notified;

int32_t moonbit_corefork_rt_attach(void) {
  atomic_store_explicit(&notified, 0, memory_order_relaxed);
  return 1;
}

void moonbit_corefork_rt_detach(void) {
  atomic_store_explicit(&notified, 0, memory_order_relaxed);
}

void moonbit_corefork_rt_notify(void) {
  atomic_store_explicit(&notified, 1, memory_order_release);
}

void moonbit_corefork_rt_notify_from_isr(void) { moonbit_corefork_rt_notify(); }

int64_t moonbit_corefork_rt_now_ms(void) {
  return (int64_t)(moonbit_hpm_monotonic_ns() / 1000000u);
}

int32_t moonbit_corefork_rt_port_kind(void) { return 4; }

void moonbit_corefork_rt_wait(int32_t timeout) {
  int64_t deadline = moonbit_corefork_rt_now_ms() + timeout;
  while (!atomic_exchange_explicit(&notified, 0, memory_order_acquire) &&
         (timeout < 0 || moonbit_corefork_rt_now_ms() < deadline)) {
    /* 裸机沿用机器时钟忙等，通知由前台或 ISR 置位。 */
  }
}

#else

#include <stdlib.h>

#ifdef _WIN32
#include <windows.h>

static SRWLOCK wake_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE wake_signal = CONDITION_VARIABLE_INIT;

static void lock_wake(void) { AcquireSRWLockExclusive(&wake_lock); }
static void unlock_wake(void) { ReleaseSRWLockExclusive(&wake_lock); }
static void signal_wake(void) { WakeConditionVariable(&wake_signal); }

int64_t moonbit_corefork_rt_now_ms(void) { return (int64_t)GetTickCount64(); }
int32_t moonbit_corefork_rt_port_kind(void) { return 2; }

#else
#include <errno.h>
#include <pthread.h>
#include <time.h>

static pthread_mutex_t wake_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake_signal = PTHREAD_COND_INITIALIZER;

static void lock_wake(void) { (void)pthread_mutex_lock(&wake_lock); }
static void unlock_wake(void) { (void)pthread_mutex_unlock(&wake_lock); }
static void signal_wake(void) { (void)pthread_cond_signal(&wake_signal); }

int64_t moonbit_corefork_rt_now_ms(void) {
  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
    abort();
  }
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

int32_t moonbit_corefork_rt_port_kind(void) {
#ifdef __APPLE__
  return 1;
#else
  return 0;
#endif
}
#endif

static int active;
static int notified;

static void set_active(int next) {
  lock_wake();
  notified = 0;
  active = next;
  unlock_wake();
}

int32_t moonbit_corefork_rt_attach(void) {
  set_active(1);
  return 1;
}
void moonbit_corefork_rt_detach(void) { set_active(0); }

void moonbit_corefork_rt_notify(void) {
  lock_wake();
  if (active) {
    notified = 1;
    signal_wake();
  }
  unlock_wake();
}

/* 宿主通过普通线程模拟 ISR 通知。 */
void moonbit_corefork_rt_notify_from_isr(void) { moonbit_corefork_rt_notify(); }

void moonbit_corefork_rt_wait(int32_t timeout) {
#ifdef _WIN32
  int64_t deadline = moonbit_corefork_rt_now_ms() + timeout;
#else
  struct timespec deadline;
  if (timeout > 0) {
    if (clock_gettime(CLOCK_REALTIME, &deadline) != 0) {
      abort();
    }
    deadline.tv_sec += timeout / 1000;
    deadline.tv_nsec += (long)(timeout % 1000) * 1000000L;
    if (deadline.tv_nsec >= 1000000000L) {
      deadline.tv_sec++;
      deadline.tv_nsec -= 1000000000L;
    }
  }
#endif
  lock_wake();
  /* 在同一把锁内检查谓词并等待，保留在阻塞之前到达的通知。 */
  while (!notified && timeout != 0) {
#ifdef _WIN32
    int64_t remaining = deadline - moonbit_corefork_rt_now_ms();
    if (timeout > 0 && remaining <= 0) {
      break;
    }
    DWORD duration = timeout < 0 ? INFINITE : (DWORD)remaining;
    if (!SleepConditionVariableSRW(&wake_signal, &wake_lock, duration, 0) &&
        GetLastError() != ERROR_TIMEOUT) {
      abort();
    }
#else
    int result = timeout < 0 ? pthread_cond_wait(&wake_signal, &wake_lock)
                             : pthread_cond_timedwait(&wake_signal, &wake_lock, &deadline);
    if (result == ETIMEDOUT) {
      break;
    }
    if (result != 0) {
      abort();
    }
#endif
  }
  notified = 0;
  unlock_wake();
}

#endif
