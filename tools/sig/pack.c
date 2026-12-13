/*
 * tools/sig/pack.c — the tree sig carries (tools/sig/link.sh): every file
 * under the directories given, as one archive sigma/sig/tools.c unpacks.
 *
 *   pack OUT DIR...
 *
 * Format (little-endian):
 *   "SIGTREE1"  u64 id  u64 count
 *   count x { u32 path length, path, u32 mode, u64 size, bytes }
 * id is the FNV-1a hash of everything after it: the unpacked tree's name,
 * so a different tree never reuses an old one; pack prints "ID SIZE" (hex
 * id, size in bytes) for the build to compile in. .sigma-cache directories
 * and .gitkeep files are left out; files are in sorted order, so the same
 * tree packs to the same bytes.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static char **paths;
static size_t npaths, cap;

static int cmp(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}

static void walk(const char *dir) {
  DIR *d = opendir(dir);
  if (!d) {
    fprintf(stderr, "pack: cannot open %s\n", dir);
    exit(1);
  }
  struct dirent *e;
  while ((e = readdir(d))) {
    const char *n = e->d_name;
    if (!strcmp(n, ".") || !strcmp(n, "..") || !strcmp(n, ".sigma-cache") || !strcmp(n, ".gitkeep"))
      continue;
    char *p;
    if (asprintf(&p, "%s/%s", dir, n) < 0)
      exit(1);
    struct stat st;
    if (lstat(p, &st) != 0)
      exit(1);
    if (S_ISDIR(st.st_mode)) {
      walk(p);
      free(p);
    } else if (S_ISREG(st.st_mode)) {
      if (npaths == cap) {
        cap = cap ? cap * 2 : 256;
        paths = realloc(paths, cap * sizeof *paths);
      }
      paths[npaths++] = p;
    } else {
      free(p);
    }
  }
  closedir(d);
}

static unsigned char *out;
static size_t len, ocap;

static void put(const void *p, size_t n) {
  if (len + n > ocap) {
    ocap = (len + n) * 2;
    out = realloc(out, ocap);
  }
  memcpy(out + len, p, n);
  len += n;
}

static void put32(uint32_t v) { put(&v, 4); }
static void put64(uint64_t v) { put(&v, 8); }

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: pack OUT DIR...\n");
    return 2;
  }
  for (int i = 2; i < argc; i++)
    walk(argv[i]);
  qsort(paths, npaths, sizeof *paths, cmp);
  put("SIGTREE1", 8);
  put64(0);
  put64(npaths);
  for (size_t i = 0; i < npaths; i++) {
    FILE *f = fopen(paths[i], "rb");
    struct stat st;
    if (!f || fstat(fileno(f), &st) != 0) {
      fprintf(stderr, "pack: cannot read %s\n", paths[i]);
      return 1;
    }
    put32(strlen(paths[i]));
    put(paths[i], strlen(paths[i]));
    put32(st.st_mode & 0777);
    put64(st.st_size);
    size_t at = len;
    put(NULL, 0);
    if (len + st.st_size > ocap) {
      ocap = (len + st.st_size) * 2;
      out = realloc(out, ocap);
    }
    if (fread(out + at, 1, st.st_size, f) != (size_t)st.st_size) {
      fprintf(stderr, "pack: short read %s\n", paths[i]);
      return 1;
    }
    len += st.st_size;
    fclose(f);
  }
  uint64_t h = 1469598103934665603ull;
  for (size_t i = 16; i < len; i++)
    h = (h ^ out[i]) * 1099511628211ull;
  memcpy(out + 8, &h, 8);
  FILE *o = fopen(argv[1], "wb");
  if (!o || fwrite(out, 1, len, o) != len || fclose(o) != 0) {
    fprintf(stderr, "pack: cannot write %s\n", argv[1]);
    return 1;
  }
  printf("0x%016llx %zu\n", (unsigned long long)h, len);
  return 0;
}
