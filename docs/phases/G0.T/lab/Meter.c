// Synthetic lab only. Keep allocation logging off for timings.
#include "Lab.h"
#include <libproc.h>
#include <mach/mach_time.h>
#include <malloc/malloc.h>
#include <os/signpost.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static uint64_t *samples, start;
static size_t len, cap;
static char label[96];
static os_log_t signposts;
static os_signpost_id_t token;
static struct rusage_info_v6 initial;
static malloc_statistics_t heap0;
static _Atomic uint64_t allocs, requested;
static int tracing;
typedef void logger_t(uint32_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t,
                      uint32_t);
extern logger_t
    *malloc_logger; // libmalloc SPI, process-local exploratory profiling only.
static void observe(uint32_t type, uintptr_t a, uintptr_t b, uintptr_t c,
                    uintptr_t result, uint32_t skip) {
  (void)a;
  (void)skip;
  if ((type & 2) && result) {
    atomic_fetch_add_explicit(&allocs, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&requested, (type & 4) ? c : b,
                              memory_order_relaxed);
  }
}
static struct rusage_info_v6 counters(void) {
  struct rusage_info_v6 info = {0};
  if (proc_pid_rusage(getpid(), RUSAGE_INFO_V6, (rusage_info_t *)&info))
    exit(81);
  return info;
}
uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
__attribute__((noinline)) void consume(const void *x, size_t len) {
  __asm__ volatile("" : : "r"(x), "r"(len) : "memory");
}
void bench_begin(const char *name, size_t capacity) {
  if (capacity == 0 || capacity > 2000000 || samples)
    exit(82);
  snprintf(label, sizeof label, "%s", name);
  cap = capacity;
  len = 0;
  samples = malloc(capacity * sizeof(*samples));
  if (!samples)
    exit(83);
  memset(samples, 1, capacity * sizeof(*samples));
  consume(samples, capacity);
  if (!signposts)
    signposts = os_log_create("local.halcyon.qualification",
                              OS_LOG_CATEGORY_POINTS_OF_INTEREST);
  token = os_signpost_id_generate(signposts);
  os_signpost_interval_begin(signposts, token, "Bench", "%{public}s", label);
  tracing = getenv("HAL_LAB_ALLOCS") != NULL;
  malloc_zone_statistics(NULL, &heap0);
  initial = counters();
  allocs = 0;
  requested = 0;
  if (tracing) {
    if (malloc_logger)
      exit(84);
    malloc_logger = observe;
  }
  start = now_ns();
}
void bench_sample(uint64_t ns) {
  if (len >= cap)
    exit(85);
  samples[len++] = ns;
}
static int cmp(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return (x > y) - (x < y);
}
static void distribution(const char *name, uint64_t *v, size_t n) {
  if (n == 0)
    exit(86);
  qsort(v, n, sizeof(*v), cmp);
  printf("{\"case\":\"%s\",\"n\":%zu,\"p50\":%llu,\"p95\":%llu,\"p99\":%llu,"
         "\"max\":%llu",
         name, n, v[(50 * n - 1) / 100], v[(95 * n - 1) / 100],
         v[(99 * n - 1) / 100], v[n - 1]);
}
void bench_aux(const char *name, uint64_t *v, size_t n) {
  distribution(name, v, n);
  puts(",\"aux\":true}");
}
void bench_end(uint64_t digest, uint64_t ops, int high, int drops,
               int rejects) {
  uint64_t end = now_ns();
  if (tracing)
    malloc_logger = NULL;
  struct rusage_info_v6 after = counters();
  malloc_statistics_t heap;
  malloc_zone_statistics(NULL, &heap);
  os_signpost_interval_end(signposts, token, "Bench");
  mach_timebase_info_data_t timebase;
  mach_timebase_info(&timebase);
  uint64_t cpu = (after.ri_user_time + after.ri_system_time -
                  initial.ri_user_time - initial.ri_system_time);
  distribution(label, samples, len);
  printf(",\"wall\":%llu,\"ops\":%llu,\"digest\":\"%016llx\",\"cpu\":%llu,"
         "\"foot\":%llu,\"peak\":%llu,\"growth\":%lld,\"heapDelta\":%lld,"
         "\"pkg\":%llu,\"irq\":%llu,\"energy\":%llu,\"instructions\":%llu,"
         "\"traced\":%d,\"allocs\":%llu,\"bytes\":%llu,\"high\":%d,\"drops\":%"
         "d,\"rejects\":%d}\n",
         end - start, ops, digest, cpu * timebase.numer / timebase.denom,
         after.ri_phys_footprint, after.ri_lifetime_max_phys_footprint,
         (int64_t)after.ri_phys_footprint - (int64_t)initial.ri_phys_footprint,
         (int64_t)heap.size_in_use - (int64_t)heap0.size_in_use,
         after.ri_pkg_idle_wkups - initial.ri_pkg_idle_wkups,
         after.ri_interrupt_wkups - initial.ri_interrupt_wkups,
         after.ri_energy_nj - initial.ri_energy_nj,
         after.ri_instructions - initial.ri_instructions, tracing, allocs,
         requested, high, drops, rejects);
  fflush(stdout);
  free(samples);
  samples = NULL;
}
#ifdef CALIBRATE
int main(void) {
  for (int j = 0; j < 2; j++) {
    bench_begin(j ? "malloc" : "clock", 10000);
    for (int i = 0; i < 10000; i++) {
      uint64_t t = now_ns();
      if (j) {
        void *x = malloc(256);
        consume(x, 256);
        free(x);
      }
      bench_sample(now_ns() - t);
    }
    bench_end(0, 10000, 0, 0, 0);
  }
}
#endif

Plan plan(int32_t action, int32_t tier) {
  static const char *labels[] = {
      "create",  "lookup",     "reduce", "retire", "snapshot",  "held",
      "publish", "allClients", "admit",  "tree",   "direction", "topology",
      "move",    "deepMove",   "solo",   "turn",   "abi",       "copyFrame"};
  static const int batches[] = {1, 128, 128, 32, 8, 8, 16, 1,   64,
                                1, 8,   1,   1,  1, 4, 1,  128, 4};
  if (action < 0 || action >= 18 || tier < 0 || tier > 2)
    exit(87);
  int rounds = tier == 2 ? 1600 : 4000;
  if (tier == 0 && action != 0 && action != 9)
    rounds = 12000;
  if (action == 7 && tier == 2)
    rounds = 1000;
  int batch = batches[action];
  if (getenv("HAL_LAB_ORACLE"))
    return (Plan){13, 1, 0, labels[action]};
  return (Plan){rounds, batch, 64, labels[action]};
}
void bench_plan(int32_t action, int32_t tier) {
  Plan p = plan(action, tier);
  bench_begin(p.name, p.rounds);
}
