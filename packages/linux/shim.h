// What Swift on Linux lacks: SQLite, and the glibc parts its module map hides.
#include <spawn.h>
#include <sqlite3.h>

int posix_spawn_file_actions_addchdir_np(posix_spawn_file_actions_t *, const char *);
int posix_spawn_file_actions_addclosefrom_np(posix_spawn_file_actions_t *, int);
int posix_openpt(int);
int grantpt(int);
int unlockpt(int);
char *ptsname(int);

// <spawn.h> and <sys/socket.h> show these only to GNU C.
enum { LINUX_SPAWN_SETSID = 0x80 };
struct linux_peer { pid_t pid; uid_t uid; gid_t gid; };
