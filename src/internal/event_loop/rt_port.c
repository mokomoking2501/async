/*
 * Copyright 2026 Afate2023
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

/* Port of the embedded event loop: a monotonic millisecond clock, a wait
 * with timeout, and a wake-up that other tasks and ISRs may call.
 *
 * FreeRTOS (RZN2L_FREERTOS_TARGET or ASYNC_RT_FREERTOS): the loop task
 * blocks on task notification index ASYNC_RT_NOTIFY_INDEX (default 1;
 * index 0 is the RZ/N2L platform's Ethernet notification), so it needs
 * configTASK_NOTIFICATION_ARRAY_ENTRIES >= 2.
 *
 * Host (tests): single-threaded; a notification only makes the next wait
 * return at once, and a wait without timeout and without a pending
 * notification aborts (nothing could ever wake the loop).
 *
 * async_rt_notify and async_rt_notify_from_isr are the C entry points for
 * drivers. They only touch C state and never call into MoonBit. */

#include <stdint.h>

#include "moonbit.h"

void async_rt_notify(void);
void async_rt_notify_from_isr(void);

#if defined(RZN2L_FREERTOS_TARGET) || defined(ASYNC_RT_FREERTOS)

#include "FreeRTOS.h"
#include "task.h"

#ifndef ASYNC_RT_NOTIFY_INDEX
#define ASYNC_RT_NOTIFY_INDEX 1
#endif

static TaskHandle_t volatile loop_task;

MOONBIT_FFI_EXPORT void moonbit_async_rt_attach(void) {
  loop_task = xTaskGetCurrentTaskHandle();
  /* Drop a notification left from an earlier loop on this task. */
  (void)ulTaskNotifyValueClearIndexed(NULL, ASYNC_RT_NOTIFY_INDEX, ~0u);
}

MOONBIT_FFI_EXPORT void moonbit_async_rt_detach(void) { loop_task = NULL; }

MOONBIT_FFI_EXPORT void moonbit_async_rt_wait(int32_t timeout_ms) {
  TickType_t ticks;
  if (timeout_ms < 0) {
    ticks = portMAX_DELAY;
  } else {
    /* Round up so that a timer never fires early. */
    ticks = (TickType_t)(((uint64_t)timeout_ms * configTICK_RATE_HZ + 999u) /
                         1000u);
  }
  (void)ulTaskNotifyTakeIndexed(ASYNC_RT_NOTIFY_INDEX, pdTRUE, ticks);
}

/* Called only from the loop task: extends the 32-bit tick count. */
MOONBIT_FFI_EXPORT int64_t moonbit_async_rt_now_ms(void) {
  static uint32_t last_ticks;
  static uint64_t wraps;
  uint32_t ticks = (uint32_t)xTaskGetTickCount();
  if (ticks < last_ticks) {
    wraps++;
  }
  last_ticks = ticks;
  return (int64_t)((((wraps << 32) | ticks) * 1000u) / configTICK_RATE_HZ);
}

MOONBIT_FFI_EXPORT int32_t moonbit_async_rt_port_kind(void) { return 3; }

void async_rt_notify(void) {
  TaskHandle_t task = loop_task;
  if (task != NULL) {
    (void)xTaskNotifyGiveIndexed(task, ASYNC_RT_NOTIFY_INDEX);
  }
}

void async_rt_notify_from_isr(void) {
  BaseType_t woken = pdFALSE;
  TaskHandle_t task = loop_task;
  if (task != NULL) {
    vTaskNotifyGiveIndexedFromISR(task, ASYNC_RT_NOTIFY_INDEX, &woken);
  }
  portYIELD_FROM_ISR(woken);
}

#else /* host */

#include <stdio.h>
#include <stdlib.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <time.h>
#endif

static int32_t pending;

MOONBIT_FFI_EXPORT void moonbit_async_rt_attach(void) { pending = 0; }

MOONBIT_FFI_EXPORT void moonbit_async_rt_detach(void) { pending = 0; }

static void sleep_ms(int32_t ms) {
#ifdef _WIN32
  Sleep((DWORD)ms);
#else
  struct timespec duration;
  duration.tv_sec = ms / 1000;
  duration.tv_nsec = (long)(ms % 1000) * 1000000L;
  while (nanosleep(&duration, &duration) != 0) {
  }
#endif
}

MOONBIT_FFI_EXPORT void moonbit_async_rt_wait(int32_t timeout_ms) {
  if (pending) {
    pending = 0;
    return;
  }
  if (timeout_ms < 0) {
    fprintf(stderr, "async: the event loop would wait forever "
                    "(no timer, no poller deadline, no notification)\n");
    abort();
  }
  if (timeout_ms > 0) {
    sleep_ms(timeout_ms);
  }
}

MOONBIT_FFI_EXPORT int64_t moonbit_async_rt_now_ms(void) {
#ifdef _WIN32
  return (int64_t)GetTickCount64();
#else
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
#endif
}

MOONBIT_FFI_EXPORT int32_t moonbit_async_rt_port_kind(void) {
#if defined(_WIN32)
  return 2;
#elif defined(__APPLE__)
  return 1;
#else
  return 0;
#endif
}

void async_rt_notify(void) { pending = 1; }

void async_rt_notify_from_isr(void) { pending = 1; }

#endif
