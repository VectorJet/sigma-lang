/*
 * sigma/sig/tools.c — run sigil and sigcc inside sig's image (sig.h).
 *
 * Every tool run is still a process of its own: sig forks, and the child
 * calls the tool's main instead of exec'ing a binary. The tools keep global
 * state, exit() on errors and never free, so a process per run is what keeps
 * them correct; the fork alone skips exec and (for sigcc and sigil) the
 * dynamic loader. sigcc's own children (its -cc1 pass and sigil) come back
 * here through sigcc's sig_tool_child hook.
 *
 * sig also carries the tree the compiler reads (the runtime, std's sources,
 * sigcc's headers: tools/sig/pack.c, zstd-packed; sig's Sigma side unpacks
 * it with std::comp::zstd). Run from a checkout (build/sig) it uses the
 * checkout's; anywhere else it unpacks its own once, into
 * $SIGMA_HOME/<id>/ (default $XDG_CACHE_HOME/sigma or ~/.cache/sigma), and
 * that is the root sigc's paths start from. The tools are named in the
 * root's build/ (DIR/build/sigil, ...), files or not.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <inttypes.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <sys/stat.h>
#include <unistd.h>

#include "sig.h"

/* the packed tree (zstd), pulled in by the assembler (SIG_TREE: its path;
   SIG_TREE_ID: its id, SIG_TREE_RAW: its size unpacked) */
#ifdef SIG_TREE
__asm__(".section .rodata.sig_tree,\"a\"\n"
        ".balign 16\n"
        ".globl sig_tree_start\n"
        ".hidden sig_tree_start\n"
        "sig_tree_start:\n"
        ".incbin \"" SIG_TREE "\"\n"
        ".globl sig_tree_end\n"
        ".hidden sig_tree_end\n"
        "sig_tree_end:\n"
        ".previous\n");
extern const unsigned char sig_tree_start[], sig_tree_end[];
#endif

static char root[4096];     /* the tree, with its '/' */
static char self_dir[4200]; /* root's build/: where the tools are named */
/* the tool this process is running, if any: its globals are no longer fresh */
static const char *running;

static int exists(const char *p) {
  struct stat st;
  return stat(p, &st) == 0;
}

static int mkdirs(char *p) {
  for (char *s = p + 1; *s; s++) {
    if (*s != '/')
      continue;
    *s = 0;
    int r = mkdir(p, 0755);
    *s = '/';
    if (r != 0 && errno != EEXIST)
      return -1;
  }
  return 0;
}

static int rm_one(const char *p, const struct stat *st, int flag, struct FTW *f) {
  (void)st, (void)flag, (void)f;
  return remove(p);
}

static uint64_t ld64(const unsigned char *p) {
  uint64_t v;
  memcpy(&v, p, 8);
  return v;
}

static uint32_t ld32(const unsigned char *p) {
  uint32_t v;
  memcpy(&v, p, 4);
  return v;
}

/* this executable's path, resolved once: /proc/self/exe, else the path the
   kernel was asked to exec (AT_EXECFN), made absolute */
static char self_exe[4096];

const char *sig_self(void) {
  if (self_exe[0])
    return self_exe;
  ssize_t n = readlink("/proc/self/exe", self_exe, sizeof self_exe - 1);
  if (n > 0) {
    self_exe[n] = 0;
    return self_exe;
  }
  const char *fn = (const char *)getauxval(AT_EXECFN);
  if (fn && realpath(fn, self_exe))
    return self_exe;
  self_exe[0] = 0;
  return self_exe;
}

/* write the tree in raw (n bytes, as tools/sig/pack.c wrote it) into dir
   (with '/'); 0 on success */
static int unpack(const char *dir, const unsigned char *p, long len) {
  const unsigned char *end = p + len;
  if (len < 24 || memcmp(p, "SIGTREE1", 8))
    return -1;
  uint64_t n = ld64(p + 16);
  p += 24;
  char path[8192];
  for (uint64_t i = 0; i < n; i++) {
    if (p + 4 > end)
      return -1;
    uint32_t pl = ld32(p);
    p += 4;
    if (pl > 4000 || p + pl + 12 > end)
      return -1;
    snprintf(path, sizeof path, "%s%.*s", dir, (int)pl, p);
    p += pl;
    uint32_t mode = ld32(p);
    uint64_t sz = ld64(p + 4);
    p += 12;
    if (p + sz > end || mkdirs(path) != 0)
      return -1;
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, mode ? mode : 0644);
    if (fd < 0)
      return -1;
    for (uint64_t w = 0; w < sz;) {
      ssize_t k = write(fd, p + w, sz - w);
      if (k <= 0) {
        close(fd);
        return -1;
      }
      w += k;
    }
    close(fd);
    p += sz;
  }
  return 0;
}

/* build/tools/NAME.runner in the unpacked tree: links to this image, which
   runs std's tool driver when started under that name (sig_runner). sigc
   and std start runners by path; the links follow the image if it moves. */
static void runner_links(void) {
  static const char *const names[] = {"build", "test", "fmt", "nit", "doc"};
  const char *exe = sig_self();
  char p[8192], cur[4096];
  if (!exe[0])
    return;
  snprintf(p, sizeof p, "%sbuild/tools/doc.runner", root);
  ssize_t n = readlink(p, cur, sizeof cur - 1);
  if (n >= 0) {
    cur[n] = 0;
    if (!strcmp(cur, exe))
      return;
  }
  for (int i = 0; i < 5; i++) {
    snprintf(p, sizeof p, "%sbuild/tools/%s.runner", root, names[i]);
    mkdirs(p);
    char tmp[8300];
    snprintf(tmp, sizeof tmp, "%s.%d", p, (int)getpid());
    if (symlink(exe, tmp) == 0 && rename(tmp, p) != 0)
      unlink(tmp);
  }
}

/* root: the checkout around build/sig, the parent of this image's directory */
static void checkout_root(void) {
  char exe[4096];
  snprintf(exe, sizeof exe, "%s", sig_self());
  char *s = strrchr(exe, '/');
  if (s)
    *s = 0;
  s = strrchr(exe, '/');
  if (s)
    s[1] = 0;
  snprintf(root, sizeof root, "%s", exe);
}

static int need_unpack;

long sig_root_find(void) {
  char probe[8192];
  checkout_root();
  snprintf(probe, sizeof probe, "%sruntime/sigma_rt.sigil", root);
  need_unpack = 0;
#ifdef SIG_TREE
  if (!exists(probe)) {
    const char *home = getenv("SIGMA_HOME"), *base = NULL;
    char b[4000];
    if (home && *home)
      snprintf(b, sizeof b, "%s", home);
    else if ((base = getenv("XDG_CACHE_HOME")) && *base)
      snprintf(b, sizeof b, "%.3900s/sigma", base);
    else if ((base = getenv("HOME")) && *base)
      snprintf(b, sizeof b, "%.3900s/.cache/sigma", base);
    else
      snprintf(b, sizeof b, "/tmp/sigma-%d", (int)getuid());
    snprintf(root, sizeof root, "%.4000s/%016" PRIx64 "/", b, (uint64_t)SIG_TREE_ID);
    snprintf(probe, sizeof probe, "%s.ok", root);
    if (exists(probe))
      runner_links();
    else
      need_unpack = 1;
  }
#endif
  snprintf(self_dir, sizeof self_dir, "%sbuild/", root);
  return need_unpack;
}

const unsigned char *sig_tree_packed(void) {
#ifdef SIG_TREE
  return sig_tree_start;
#else
  return NULL;
#endif
}

long sig_tree_packed_len(void) {
#ifdef SIG_TREE
  return sig_tree_end - sig_tree_start;
#else
  return 0;
#endif
}

long sig_tree_raw_len(void) {
#ifdef SIG_TREE
  return SIG_TREE_RAW;
#else
  return 0;
#endif
}

long sig_root_unpack(const unsigned char *raw, long n) {
  /* unpack beside the root, then rename into place: a racing sig either
     wins or finds the other's finished tree */
  char tmp[8192], tmpd[8192], ok[8300], dst[8192];
  snprintf(tmp, sizeof tmp, "%.*s.tmp.%d/", (int)strlen(root) - 1, root, (int)getpid());
  snprintf(tmpd, sizeof tmpd, "%.*s", (int)strlen(tmp) - 1, tmp);
  if (!raw || mkdirs(tmp) != 0 || unpack(tmp, raw, n) != 0) {
    fprintf(stderr, "sig: cannot unpack its standard library into %s\n", tmpd);
    nftw(tmpd, rm_one, 16, FTW_DEPTH | FTW_PHYS);
    return -1;
  }
  snprintf(ok, sizeof ok, "%s.ok", tmp);
  int fd = open(ok, O_WRONLY | O_CREAT, 0644);
  if (fd >= 0)
    close(fd);
  snprintf(dst, sizeof dst, "%.*s", (int)strlen(root) - 1, root);
  if (rename(tmpd, dst) != 0)
    nftw(tmpd, rm_one, 16, FTW_DEPTH | FTW_PHYS);
  snprintf(ok, sizeof ok, "%s.ok", root);
  if (!exists(ok))
    return -1;
  runner_links();
  return 0;
}

const char *sig_root_path(void) {
  return root;
}

static const char *base_of(const char *p) {
  const char *s = strrchr(p, '/');
  return s ? s + 1 : p;
}

static long run(const char *name, int argc, char **argv) {
  running = name;
  if (!strcmp(name, "sigil"))
    return sigil_main(argc, argv);
  if (!strcmp(name, "sigcc"))
    return sigcc_main(argc, argv);
  return -1;
}

/* argv[0] for a tool: DIR/name, so sigcc finds its headers and its sigil
   (which sig_tool_child then recognizes) next to the image */
static char *tool_path(const char *name) {
  char *p = malloc(strlen(self_dir) + strlen(name) + 1);
  strcpy(p, self_dir);
  strcat(p, name);
  return p;
}

long sig_tool_main(long argc, char **argv) {
  const char *b = base_of(argv[0]);
  if (!strcmp(b, "sigil") || !strcmp(b, "sigcc")) {
    argv[0] = tool_path(b);
    return run(b, (int)argc, argv);
  }
  if (argc > 1) {
    const char *c = argv[1];
    if (!strcmp(c, "cc"))
      c = "sigcc";
    if (!strcmp(c, "sigil") || !strcmp(c, "sigcc")) {
      argv[1] = tool_path(c);
      return run(c, (int)argc - 1, argv + 1);
    }
  }
  return -1;
}

long sig_sigld_args(long argc, char **argv) {
  if (!strcmp(base_of(argv[0]), "sigld")) {
    argv[0] = tool_path("sigld");
    return 0;
  }
  if (argc > 1 && (!strcmp(argv[1], "ld") || !strcmp(argv[1], "sigld"))) {
    argv[1] = tool_path("sigld");
    return 1;
  }
  return -1;
}

long sig_is_sigld(char **argv) {
  size_t n = strlen(self_dir);
  return n && !strncmp(argv[0], self_dir, n) && !strcmp(argv[0] + n, "sigld");
}

long sig_runner(char **argv) {
  const char *b = base_of(argv[0]);
  static const char *const names[] = {"build.runner", "test.runner", "fmt.runner", "nit.runner", "doc.runner"};
  for (int i = 0; i < 5; i++)
    if (!strcmp(b, names[i]))
      return i;
  return -1;
}

void sig_tool_child(char **argv, const char *env) {
  size_t n = strlen(self_dir);
  if (!n || strncmp(argv[0], self_dir, n))
    return;
  const char *name = argv[0] + n;
  if (strcmp(name, "sigil") && strcmp(name, "sigcc"))
    return;
  /* a tool running itself again (sigcc's -cc1 pass) needs fresh globals:
     exec this image under the tool's name */
  if (running && !strcmp(running, name)) {
    if (env)
      putenv((char *)env);
    execv(sig_self(), argv);
    return;
  }
  /* what an exec would do: caught signals (sigc's SIGSEGV handler) back
     to their defaults, ignored ones stay ignored */
  for (int s = 1; s < NSIG; s++) {
    struct sigaction sa;
    if (sigaction(s, NULL, &sa) == 0 && sa.sa_handler != SIG_IGN && sa.sa_handler != SIG_DFL) {
      sa.sa_handler = SIG_DFL;
      sa.sa_flags = 0;
      sigemptyset(&sa.sa_mask);
      sigaction(s, &sa, NULL);
    }
  }
  stack_t ss = {.ss_flags = SS_DISABLE};
  sigaltstack(&ss, NULL);
  if (env)
    putenv((char *)env);
  int argc = 0;
  while (argv[argc])
    argc++;
  exit((int)run(name, argc, argv));
}
