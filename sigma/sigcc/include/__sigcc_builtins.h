#ifndef __SIGCC_BUILTINS_H
#define __SIGCC_BUILTINS_H
// Included before every translation unit (main.c, cc1): the types GCC and
// Clang have built in. musl's bits/alltypes.h names __builtin_va_list
// without including stdarg.h.

// va_list has the target ABI's layout, so a va_list passes to libc's
// v*printf; the operations are builtins that sigcc lowers to sigIL's
// vastart / vaarg (sigil_backend.c).
#if defined(__x86_64__)
typedef struct {
  unsigned int gp_offset;
  unsigned int fp_offset;
  void *overflow_arg_area;
  void *reg_save_area;
} __builtin_va_elem;
typedef __builtin_va_elem __builtin_va_list[1];
#elif defined(__aarch64__)
typedef struct __builtin_va_tag {
  void *__stack;
  void *__gr_top;
  void *__vr_top;
  int __gr_offs;
  int __vr_offs;
} __builtin_va_list;
#else
typedef void *__builtin_va_list;
#endif

#endif
