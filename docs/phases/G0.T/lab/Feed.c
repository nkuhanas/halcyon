// The same three native publisher threads feed the Swift and Rust inboxes.
// Only the clock, publisher and reporting functions are shared here.
#include "Lab.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void *context;
static Sink sink;
static pthread_t workers[3];
static _Atomic int stale;
static int total, pace, burst;
static uint64_t initial;
static mach_timebase_info_data_t base;
static void *produce(void *raw) {
  unsigned s = (unsigned)(uintptr_t)raw;
  uint64_t pause = 0;
  for (unsigned i = 0; i < (unsigned)total; i++) {
    if ((i % 5 == 0 ? 2 : i % 2) != s)
      continue;
    uint64_t due = initial + (burst ? 0 : (uint64_t)i * 1000000000ull / pace);
    if (!burst) {
      mach_wait_until(due * base.denom / base.numer);
      if (s == 0 && !pause && i >= (unsigned)total / 3) {
        atomic_store(&stale, 1);
        pause = 1;
        usleep(250000); // One provider hangs, then catches up.
        atomic_store(&stale, 0);
      }
    }
    sink(context, (Signal){now_ns(), due, i, s});
  }
  sink(context, (Signal){0, 0, 0, 3});
  return NULL;
}

int feed_start(void *ctx, Sink ingest, int rate, int flood) {
  context = ctx;
  sink = ingest;
  burst = flood;
  pace = rate;
  total = flood ? 60000 : 2 * rate;
  mach_timebase_info(&base);
  initial = now_ns() + (burst ? 0 : 5000000);
  for (int i = 0; i < 3; i++) {
    if (pthread_create(&workers[i], NULL, produce, (void *)(uintptr_t)i))
      exit(91);
  }
  return total;
}

void feed_join(void) {
  for (int i = 0; i < 3; i++)
    pthread_join(workers[i], NULL);
}
int feed_stale(void) { return atomic_load(&stale); }
void feed_stats(int invalid, int stale, int gaps, int resumed,
                int provider_loss, int cancelled) {
  printf("{\"case\":\"feedStats\",\"invalid\":%d,\"stale\":%d,\"gaps\":%d,"
         "\"resumed\":%d,\"droppedProviders\":%d,\"cancelled\":%d}\n",
         invalid, stale, gaps, resumed, provider_loss, cancelled);
}
