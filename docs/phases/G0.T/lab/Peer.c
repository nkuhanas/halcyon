// AF_UNIX only in an ephemeral 0700 directory. One child, one fixed response,
// no commands.
#include "Lab.h"
#include <Security/Security.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/message.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#define CHECK(x)                                                               \
  do {                                                                         \
    if (!(x)) {                                                                \
      fprintf(stderr, "peer check line %d, errno %d\n", __LINE__, errno);      \
      _exit(73);                                                               \
    }                                                                          \
  } while (0)
static const int spins = 108;
static SecRequirementRef other;
static CFDataRef mine;
static CFDataRef codehash(SecCodeRef code) {
  CFDictionaryRef facts = NULL;
  CHECK(SecCodeCopySigningInformation(code, kSecCSSigningInformation, &facts) ==
        errSecSuccess);
  CFDataRef digest = CFDictionaryGetValue(facts, kSecCodeInfoUnique);
  CHECK(digest && CFDataGetLength(digest) > 0);
  CFRetain(digest);
  CFRelease(facts);
  return digest;
}
static void setup(void) {
  SecCodeRef code = NULL;
  CHECK(SecCodeCopySelf(kSecCSDefaultFlags, &code) == errSecSuccess);
  mine = codehash(code);
  CFRelease(code);
  CHECK(SecRequirementCreateWithString(
            CFSTR("identifier \"invalid.fixture.never\""), 0, &other) ==
        errSecSuccess);
}
static int inspect(int fd) {
  uid_t uid;
  gid_t gid;
  CHECK(getpeereid(fd, &uid, &gid) == 0 && uid == geteuid());
  audit_token_t token;
  socklen_t size = sizeof token;
  if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) ||
      size != sizeof token)
    return 0;
  CFDataRef data = CFDataCreate(NULL, (const UInt8 *)&token, sizeof token);
  const void *keys[] = {kSecGuestAttributeAudit}, *vals[] = {data};
  CFDictionaryRef attributes =
      CFDictionaryCreate(NULL, keys, vals, 1, &kCFTypeDictionaryKeyCallBacks,
                         &kCFTypeDictionaryValueCallBacks);
  SecCodeRef guest = NULL;
  OSStatus result = SecCodeCopyGuestWithAttributes(NULL, attributes, 0, &guest);
  CFRelease(attributes);
  CFRelease(data);
  if (result != errSecSuccess)
    return -1;
  CFDataRef remote = codehash(guest);
  int ok =
      CFEqual(mine, remote) &&
      SecCodeCheckValidity(guest, kSecCSDefaultFlags, NULL) == errSecSuccess &&
      SecCodeCheckValidity(guest, kSecCSDefaultFlags, other) ==
          errSecCSReqFailed;
  CFRelease(remote);
  CFRelease(guest);
  return ok ? 1 : -2;
}

int main(void) {
  alarm(12);
  umask(077);
  char dir[] = "local.XXXXXXXX";
  CHECK(mkdtemp(dir));
  struct sockaddr_un endpoint = {.sun_family = AF_UNIX};
  snprintf(endpoint.sun_path, sizeof endpoint.sun_path, "%s/peer", dir);
  int listener = socket(AF_UNIX, SOCK_STREAM, 0);
  CHECK(listener >= 0 &&
        bind(listener, (struct sockaddr *)&endpoint, sizeof endpoint) == 0 &&
        listen(listener, 1) == 0);
  pid_t child = fork();
  CHECK(child >= 0);
  if (child == 0)
    close(listener);
  alarm(10);
  setup();
  int rejected = 0;
  for (int i = 0; i < spins; i++) {
    if (i == 8 && !child)
      bench_begin("peerCheck", spins - 8);
    uint64_t t = now_ns();
    if (!child) {
      int fd = socket(AF_UNIX, SOCK_STREAM, 0);
      CHECK(fd >= 0 &&
            connect(fd, (struct sockaddr *)&endpoint, sizeof endpoint) == 0);
      int result = inspect(fd);
      char reply;
      CHECK(read(fd, &reply, 1) == 1);
      if (result != 1 || reply != 'Y')
        rejected++;
      CHECK(write(fd, ".", 1) == 1);
      close(fd);
      if (i >= 8)
        bench_sample(now_ns() - t);
    } else {
      int fd = accept(listener, NULL, NULL);
      CHECK(fd >= 0);
      char ack;
      CHECK(write(fd, inspect(fd) == 1 ? "Y" : "N", 1) == 1 &&
            read(fd, &ack, 1) == 1 && ack == '.');
      close(fd);
    }
  }
  if (!child) {
    bench_end(0, spins - 8, 1, 0, rejected);
    return 0;
  }
  int status;
  CHECK(waitpid(child, &status, 0) == child && WIFEXITED(status) &&
        WEXITSTATUS(status) == 0);
  close(listener);
  CHECK(!unlink(endpoint.sun_path) && !rmdir(dir));
  return 0;
}
