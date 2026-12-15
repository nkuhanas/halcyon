// Private inherited endpoints between two CLI processes. No named port or
// network.
#include "Lab.h"
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#define PEER_LIMIT 102
#define LIMIT (1024 * 1024)
#define ENSURE(ok)                                                             \
  do {                                                                         \
    if (!(ok)) {                                                               \
      fprintf(stderr, "ipc check line %d, errno %d\n", __LINE__, errno);       \
      _exit(93);                                                               \
    }                                                                          \
  } while (0)
typedef struct {
  uint32_t op, seq, bytes, epoch;
} Header;
enum { CAPS = 1, SNAP, RECEIPT, EVENTS, METADATA, BLOCK, SHARED, BIG };
typedef struct {
  int r, w;
} Pair;
typedef struct {
  Header input;
  int read;
  size_t remaining, offset;
  unsigned repeat;
  int closed;
} Pending;
static unsigned char payload[LIMIT + sizeof(Header)],
    received[sizeof(Header) + LIMIT], *shared;
static int clients, windows;
static Pair ends[PEER_LIMIT][2];
static pid_t server;

static size_t size_of(unsigned op) {
  switch (op) {
  case CAPS:
    return 512;
  case SNAP:
    return (size_t)windows * 16;
  case RECEIPT:
    return 96;
  case EVENTS:
    return 32;
  case METADATA:
  case SHARED:
    return 128;
  case BLOCK:
    return LIMIT;
  case BIG:
    return 256 * 1024;
  default:
    return LIMIT + 1;
  }
}
static void link_pair(int i, int pipes) {
  int p[2], q[2];
  if (pipes) {
    ENSURE(!pipe(p) && !pipe(q));
    ends[i][0] = (Pair){p[0], q[1]};
    ends[i][1] = (Pair){q[0], p[1]};
  } else {
    ENSURE(!socketpair(AF_UNIX, SOCK_STREAM, 0, p));
    ends[i][0] = (Pair){p[0], p[0]};
    ends[i][1] = (Pair){p[1], p[1]};
  }
}
static void close_pair(Pair p) {
  close(p.r);
  if (p.r != p.w)
    close(p.w);
}
static void serve(void) {
  struct pollfd pollers[PEER_LIMIT];
  Pending ps[PEER_LIMIT] = {0};
  int active = clients + 1;
  for (int i = 0; i <= clients; i++) {
    close_pair(ends[i][0]);
    Pair p = ends[i][1];
    ENSURE(fcntl(p.r, F_SETFL, O_NONBLOCK) == 0 &&
           fcntl(p.w, F_SETFL, O_NONBLOCK) == 0);
  }
  for (int i = 0; i < LIMIT; i++)
    payload[i + sizeof(Header)] = (unsigned char)((i * 13 + (i >> 12)) & 255);
  while (active > 0) {
    for (int i = 0; i <= clients; i++) {
      Pair p = ends[i][1];
      pollers[i] =
          (struct pollfd){ps[i].closed ? -1 : (ps[i].remaining ? p.w : p.r),
                          ps[i].remaining ? POLLOUT : POLLIN, 0};
    }
    int ready = poll(pollers, clients + 1, 5000);
    if (ready < 0 && errno == EINTR)
      continue;
    ENSURE(ready > 0);
    for (int i = 0; i <= clients; i++) {
      if (!pollers[i].revents)
        continue;
      Pair p = ends[i][1];
      Pending *s = ps + i;
      if (!s->remaining) {
        ssize_t n =
            read(p.r, ((char *)&s->input) + s->read, sizeof(Header) - s->read);
        if (n < 0 && (errno == EAGAIN || errno == EINTR))
          continue;
        if (n <= 0)
          goto lost;
        s->read += n;
        if ((size_t)s->read != sizeof(Header))
          continue;
        Header h = s->input;
        if (h.epoch != 7 || h.bytes > LIMIT || h.bytes != size_of(h.op))
          goto lost;
        s->read = 0;
        s->offset = 0;
        s->repeat = h.op == EVENTS ? 32 : 1;
        if (h.op == SHARED) {
          memcpy(shared, payload + sizeof(Header), LIMIT);
          memcpy(shared, &h.seq, 4);
        }
        s->remaining = sizeof(Header) + h.bytes;
      }
      Header reply = s->input;
      if (reply.op == EVENTS)
        reply.seq += 32 - s->repeat;
      memcpy(payload, &reply, sizeof(reply));
      ssize_t written = write(p.w, payload + s->offset, s->remaining);
      if (written < 0 && (errno == EAGAIN || errno == EINTR))
        continue;
      if (written <= 0)
        goto lost;
      s->offset += written;
      s->remaining -= written;
      if (s->remaining == 0 && --s->repeat > 0) {
        s->remaining = sizeof(Header) + reply.bytes;
        s->offset = 0;
      }
      continue;
    lost:
      close_pair(p);
      s->closed = 1;
      active--;
    }
  }
  _exit(0);
}
static void request(int client, unsigned op, unsigned seq) {
  Header h = {op, seq, (uint32_t)size_of(op), 7};
  ENSURE(write(ends[client][0].w, &h, sizeof h) == sizeof h);
}
static uint64_t response(int client, unsigned op, unsigned seq) {
  unsigned repeat = op == EVENTS ? 32 : 1;
  uint64_t h = 0;
  for (unsigned k = 0; k < repeat; k++) {
    size_t off = 0, length = size_of(op) + sizeof(Header);
    while (off < length) {
      ssize_t n = read(ends[client][0].r, received + off, length - off);
      if (n < 0 && errno == EINTR)
        continue;
      ENSURE(n > 0);
      off += n;
    }
    Header result;
    memcpy(&result, received, sizeof(Header));
    ENSURE(result.op == op && result.seq == seq + k &&
           result.bytes == size_of(op) && result.epoch == 7);
    h += result.seq;
    if (op == SHARED || op == BLOCK || op == BIG) {
      const unsigned char *b =
          op == SHARED ? shared : received + sizeof(Header);
      if (op == SHARED) {
        uint32_t id;
        memcpy(&id, b, 4);
        ENSURE(id == seq);
      }
      unsigned limit = op == BIG ? 256 * 1024 : LIMIT;
      for (unsigned i = 4095; i < limit; i += 4096) {
        ENSURE(b[i] == (unsigned char)((i * 13 + (i >> 12)) & 255));
        h += b[i];
      }
    }
  }
  return h;
}
static rusage_info_current peer_usage(void) {
  rusage_info_current u;
  ENSURE(!proc_pid_rusage(server, RUSAGE_INFO_CURRENT, (rusage_info_t *)&u));
  return u;
}
static void phase(const char *label, unsigned op, int rounds, int width) {
  uint64_t starts[PEER_LIMIT], h = 0;
  struct pollfd pf[PEER_LIMIT];
  rusage_info_current u = {0};
  for (int round = -24; round < rounds; round++) {
    if (round == 0) {
      u = peer_usage();
      bench_begin(label, rounds * width);
    }
    for (int i = 0; i < width; i++) {
      starts[i] = now_ns();
      request(i, op, (round + 24) * width + i);
      pf[i] = (struct pollfd){ends[i][0].r, POLLIN, 0};
    }
    int left = width;
    while (left > 0) {
      if (width > 1)
        ENSURE(poll(pf, width, 3000) > 0);
      for (int i = 0; i < width; i++)
        if (width == 1 || pf[i].revents) {
          h += response(i, op, (round + 24) * width + i);
          if (round >= 0)
            bench_sample(now_ns() - starts[i]);
          pf[i].fd = -1;
          left--;
        }
    }
  }
  bench_end(h, rounds * width * (op == EVENTS ? 32 : 1), width, 0, 0);
  rusage_info_current v = peer_usage();
  mach_timebase_info_data_t timebase;
  mach_timebase_info(&timebase);
  uint64_t cpu =
      v.ri_user_time + v.ri_system_time - u.ri_user_time - u.ri_system_time;
  printf("{\"case\":\"%s.peer\",\"cpu\":%llu,\"foot\":%llu,\"peak\":%llu,"
         "\"irq\":%llu,\"energy\":%llu}\n",
         label, cpu * timebase.numer / timebase.denom, v.ri_phys_footprint,
         v.ri_lifetime_max_phys_footprint,
         v.ri_interrupt_wkups - u.ri_interrupt_wkups,
         v.ri_energy_nj - u.ri_energy_nj);
}

int main(int argc, char **argv) {
  ENSURE(argc == 3);
  signal(SIGPIPE, SIG_IGN);
  int tier = atoi(argv[1]), pipes = strcmp(argv[2], "pipe") == 0;
  ENSURE(tier >= 0 && tier < 3);
  clients = (int[]){6, 24, 100}[tier];
  windows = (int[]){30, 150, 1000}[tier];
  shared =
      mmap(NULL, LIMIT, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
  ENSURE(shared != MAP_FAILED);
  for (int i = 0; i <= clients; i++)
    link_pair(i, pipes);
  server = fork();
  ENSURE(server >= 0);
  if (server == 0)
    serve();
  for (int i = 0; i <= clients; i++)
    close_pair(ends[i][1]);
  phase("capabilities", CAPS, 1200, 1);
  phase("snapshot", SNAP, 1200, 1);
  phase("receipt", RECEIPT, 1200, 1);
  phase("eventBatch", EVENTS, 200, 1);
  phase("metadata", METADATA, 1200, 1);
  phase("bounded256", BIG, 160, 1);
  phase("copy1M", BLOCK, 128, 1);
  phase("shared1M", SHARED, 128, 1);
  phase("concurrent", SNAP, 100, clients);
  request(clients, BLOCK, 22); // The extra client never drains this response.
  struct pollfd blocked = {ends[clients][0].r, POLLIN, 0};
  ENSURE(poll(&blocked, 1, 3000) > 0);
  phase("blocked", RECEIPT, 400, 1);
  close_pair(ends[clients][0]);
  phase("afterDisconnect", RECEIPT, 400, 1);
  for (int i = 0; i < clients; i++)
    close_pair(ends[i][0]);
  int status;
  ENSURE(waitpid(server, &status, 0) == server && WIFEXITED(status) &&
         !WEXITSTATUS(status));
  munmap(shared, LIMIT);
}
