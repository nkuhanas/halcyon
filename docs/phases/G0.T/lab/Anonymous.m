// This deliberately measures anonymous Foundation XPC in one process.
// A test of a separately signed cross-process service requires a different
// gate.
#import "Lab.h"
#import <Foundation/Foundation.h>
#include <unistd.h>

@protocol Synthetic
- (void)read:(uint64_t)token
        kind:(uint32_t)kind
       reply:(void (^)(uint64_t, NSData *))reply;
@end

@interface Echo : NSObject <NSXPCListenerDelegate, Synthetic>
@property(nonatomic, copy) NSArray<NSData *> *blobs;
@end

@implementation Echo
- (BOOL)listener:(NSXPCListener *)listener
    shouldAcceptNewConnection:(NSXPCConnection *)peer {
  (void)listener;
  if (peer.processIdentifier != getpid())
    return NO;
  peer.exportedInterface =
      [NSXPCInterface interfaceWithProtocol:@protocol(Synthetic)];
  peer.exportedObject = self;
  [peer resume];
  return YES;
}
- (void)read:(uint64_t)token
        kind:(uint32_t)kind
       reply:(void (^)(uint64_t, NSData *))reply {
  if (kind >= self.blobs.count)
    _exit(89);
  reply(token, self.blobs[kind]);
}
@end

static void phase(id<Synthetic> proxy, int kind, const char *name,
                  NSUInteger bytes, int rounds, int width) {
  uint64_t *elapsed = calloc(width, sizeof(uint64_t));
  dispatch_group_t group = dispatch_group_create();
  uint64_t digest = 0;
  for (int r = -16; r < rounds; r++)
    @autoreleasepool {
      if (r == 0)
        bench_begin(name, rounds * width);
      for (int i = 0; i < width; i++) {
        uint64_t start = now_ns(), index = (r + 16) * width + i;
        dispatch_group_enter(group);
        [proxy read:index
               kind:kind
              reply:^(uint64_t token, NSData *data) {
                if (token != index || data.length != bytes)
                  _exit(90);
                consume(data.bytes, bytes);
                elapsed[i] = now_ns() - start;
                dispatch_group_leave(group);
              }];
        digest += index;
      }
      if (dispatch_group_wait(
              group, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)))
        _exit(94);
      if (r >= 0)
        for (int i = 0; i < width; i++)
          bench_sample(elapsed[i]);
    }
  bench_end(digest, (uint64_t)rounds * width, width, 0, 0);
  free(elapsed);
}

int main(int argc, char **argv) {
  if (argc != 2)
    return 32;
  int t = atoi(argv[1]);
  if (t < 0 || t > 2)
    return 33;
  int clients = (int[]){6, 24, 100}[t],
      snapshot = (int[]){30, 150, 1000}[t] * 16;
  @autoreleasepool {
    Echo *owner = [Echo new];
    owner.blobs = @[
      [NSMutableData dataWithLength:96],
      [NSMutableData dataWithLength:snapshot],
      [NSMutableData dataWithLength:1024 * 1024]
    ];
    NSXPCListener *listener = [NSXPCListener anonymousListener];
    listener.delegate = owner;
    [listener resume];
    NSXPCConnection *cli =
        [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
    cli.remoteObjectInterface =
        [NSXPCInterface interfaceWithProtocol:@protocol(Synthetic)];
    [cli resume];
    id<Synthetic> proxy =
        [cli remoteObjectProxyWithErrorHandler:^(NSError *err) {
          fprintf(stderr, "fixture XPC error %ld\n", (long)err.code);
          _exit(88);
        }];
    phase(proxy, 0, "receipt", 96, 1200, 1);
    phase(proxy, 1, "snapshot", snapshot, 1200, 1);
    phase(proxy, 1, "concurrent", snapshot, 50, clients);
    phase(proxy, 2, "blob1M", 1024 * 1024, 128, 1);
    [cli invalidate];
    [listener invalidate];
  }
}
