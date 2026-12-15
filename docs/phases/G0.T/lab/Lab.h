#pragma once
#include <stddef.h>
#include <stdint.h>

uint64_t now_ns(void);
void bench_begin(const char *name, size_t capacity);
void bench_sample(uint64_t ns);
void bench_end(uint64_t digest, uint64_t operations, int high_water, int drops,
               int rejects);
void bench_aux(const char *name, uint64_t *samples, size_t count);
void consume(const void *bytes, size_t length);

typedef struct {
  uint32_t id, generation, workspace, value;
} Change;
typedef struct {
  uint64_t digest, written;
} Result;

// Borrowed buffers for the duration of the call only. Version 1, same process.
void *lab_v1_create(int32_t tier, int32_t deep);
void lab_v1_destroy(void *handle);
Result lab_v1_step(void *handle, uint32_t action, uint32_t step, Change *out,
                   size_t count);
uint64_t lab_v1_identity(uint64_t n);

typedef struct {
  int32_t rounds, batch, warm;
  const char *name;
} Plan;
Plan plan(int32_t action, int32_t tier);
void bench_plan(int32_t action, int32_t tier);

typedef struct {
  uint64_t at, due;
  uint32_t tick, source;
} Signal;
typedef void (*Sink)(void *, Signal);
int feed_start(void *ctx, Sink ingest, int rate, int flood);
int feed_stale(void);
void feed_join(void);
void feed_stats(int invalid, int stale, int gaps, int resumed,
                int provider_loss, int cancelled);
