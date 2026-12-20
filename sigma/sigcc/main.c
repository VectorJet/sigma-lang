#include "sigcc.h"

typedef enum {
  FILE_NONE, FILE_C, FILE_ASM, FILE_OBJ, FILE_AR, FILE_DSO,
} FileType;

StringArray include_paths;
bool opt_fcommon = false;
bool opt_c89;
bool opt_fp_contract = true;
bool opt_fwrapv;
char *target_arch = "amd64";
bool target_ldbl128;
bool opt_fpic;

static FileType opt_x;
static StringArray opt_include;
static bool opt_E;
static bool opt_c;
static int opt_strict_aliasing = -1;  /* -f[no-]strict-aliasing; -1: by -O */
static bool opt_fpie;   /* -fpie/-fPIE: --pic (executables); -fpic/-fPIC: --pic=shared */
static bool opt_g;      /* -g: sigil -g (CFI -> .eh_frame) for -c */
char *opt_olevel; /* -O<n>: forwarded to sigil for -c; -O0 also skips unroll.c */
static bool opt_emit_decls;
static bool opt_M;
static bool opt_MD;
static bool opt_MMD;
static bool opt_MP;
static bool opt_cc1;
static bool opt_hash_hash_hash;
static char *opt_MF;
static char *opt_MT;
static char *opt_o;
static char *temporary_sigil_file;
static char *temporary_sigil_dir;

static StringArray std_include_paths;

char *base_file;
static char *output_file;

static StringArray input_paths;

static void usage(int status) {
  fprintf(stderr, "sigcc [ -S | -c ] [ --emit-decls ] [ --sigil-target=amd64|arm64|rv64 ] [ -o <path> ] <file.c>\n");
  exit(status);
}

static bool take_arg(char *arg) {
  char *x[] = {
    "-o", "-I", "-idirafter", "-include", "-x", "-MF", "-MT",
  };

  for (int i = 0; i < sizeof(x) / sizeof(*x); i++)
    if (!strcmp(arg, x[i]))
      return true;
  return false;
}

// Directory of the target's multiarch system headers.
static char *multiarch_include_dir = "/usr/include/x86_64-linux-gnu";

// sigcc compiles for one of sigil's targets: its system
// headers, arch macros and plain-char signedness (--sigil-target=).
static char *opt_sigil_target;
static char *opt_ctx_query;

static char *default_sigil_target(void) {
#if defined(__aarch64__) || defined(_M_ARM64)
  return "arm64";
#elif defined(__riscv) && __riscv_xlen == 64
  return "rv64";
#else
  return "amd64";
#endif
}

// --ctx-query=NAME (sigma/compiler/infrastructure/context/ask): sigcc's own
// answer about C on the target, from the type records it compiles with.
// One line on stdout; 2 for an unknown name.
static int ctx_query(char *name) {
  if (!strcmp(name, "c_int_bytes"))
    printf("%d\n", ty_int->size);
  else if (!strcmp(name, "c_long_bytes"))
    printf("%d\n", ty_long->size);
  else if (!strcmp(name, "c_ptr_bytes"))
    printf("%d\n", pointer_to(ty_char)->size);
  else if (!strcmp(name, "c_char_signed"))
    printf("%d\n", ty_char->is_unsigned ? 0 : 1);
  else {
    zork_report(ZORK_DRIVER, "D051", 0, 0, 0,
                "unknown context query '%s' (c_int_bytes, c_long_bytes, c_ptr_bytes, c_char_signed)", name);
    return 2;
  }
  return 0;
}

static void configure_sigil_target(void) {
  define_macro("__SIZEOF_INT128__", "16");
  define_macro("__int128_t", "__int128");
  define_macro("__uint128_t", "unsigned __int128");
  define_macro("__sigcc__", "1");
  char *t = opt_sigil_target ? opt_sigil_target : default_sigil_target();
  target_arch = t;
  if (!strcmp(t, "amd64")) {
    if (file_exists("/usr/x86_64-linux-gnu/include/bits"))
      multiarch_include_dir = "/usr/x86_64-linux-gnu/include";
    return;
  }
  undef_macro("__x86_64");
  undef_macro("__x86_64__");
  undef_macro("__amd64");
  undef_macro("__amd64__");
  define_macro("__CHAR_UNSIGNED__", "1");
  ty_char->is_unsigned = true;
  target_ldbl128 = true;
  if (!strcmp(t, "arm64")) {
    define_macro("__aarch64__", "1");
    define_macro("__ARM_64BIT_STATE", "1");
    multiarch_include_dir = file_exists("/usr/aarch64-linux-gnu/include/bits")
      ? "/usr/aarch64-linux-gnu/include" : "/usr/include/aarch64-linux-gnu";
  } else if (!strcmp(t, "rv64")) {
    define_macro("__riscv", "1");
    define_macro("__riscv_xlen", "64");
    define_macro("__riscv_flen", "64"); // lp64d: <setjmp.h> sizes jmp_buf by it
    define_macro("__riscv_float_abi_double", "1");
    multiarch_include_dir = file_exists("/usr/riscv64-linux-gnu/include/bits")
      ? "/usr/riscv64-linux-gnu/include" : "/usr/include/riscv64-linux-gnu";
  } else {
    error("unknown --sigil-target: %s (expected amd64, arm64 or rv64)", t);
  }
}

static void add_default_include_paths(char *argv0) {
  // sigcc's own headers (stddef.h, stdarg.h, ...): installed next to the
  // binary, else in the source tree it was built from (build/sigcc).
  char *bindir = dirname(strdup(argv0));
  char *inc = format("%s/include", bindir);
  if (!file_exists(format("%s/stddef.h", inc)))
    inc = format("%s/../sigma/sigcc/include", bindir);
#ifdef SIGCC_INCLUDE_DIR
  if (!file_exists(format("%s/stddef.h", inc)))
    inc = SIGCC_INCLUDE_DIR;
#endif
  strarray_push(&include_paths, inc);

  // Add standard include paths.
  strarray_push(&include_paths, "/usr/local/include");
  strarray_push(&include_paths, multiarch_include_dir);
  strarray_push(&include_paths, "/usr/include");

  // Keep a copy of the standard include paths for -MMD option.
  for (int i = 0; i < include_paths.len; i++)
    strarray_push(&std_include_paths, include_paths.data[i]);
}

static void define(char *str) {
  char *eq = strchr(str, '=');
  if (eq)
    define_macro(strndup(str, eq - str), eq + 1);
  else
    define_macro(str, "1");
}

static FileType parse_opt_x(char *s) {
  if (!strcmp(s, "c"))
    return FILE_C;
  if (!strcmp(s, "assembler"))
    return FILE_ASM;
  if (!strcmp(s, "none"))
    return FILE_NONE;
  error("<command line>: unknown argument for -x: %s", s);
}

static char *quote_makefile(char *s) {
  char *buf = calloc(1, strlen(s) * 2 + 1);

  for (int i = 0, j = 0; s[i]; i++) {
    switch (s[i]) {
    case '$':
      buf[j++] = '$';
      buf[j++] = '$';
      break;
    case '#':
      buf[j++] = '\\';
      buf[j++] = '#';
      break;
    case ' ':
    case '\t':
      for (int k = i - 1; k >= 0 && s[k] == '\\'; k--)
        buf[j++] = '\\';
      buf[j++] = '\\';
      buf[j++] = s[i];
      break;
    default:
      buf[j++] = s[i];
      break;
    }
  }
  return buf;
}

static void parse_args(int argc, char **argv) {
  // Make sure that all command line options that take an argument
  // have an argument.
  for (int i = 1; i < argc; i++)
    if (take_arg(argv[i]))
      if (!argv[++i])
        usage(1);

  StringArray idirafter = {};

  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-###")) {
      opt_hash_hash_hash = true;
      continue;
    }

    if (!strcmp(argv[i], "-cc1")) {
      opt_cc1 = true;
      continue;
    }

    if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h"))
      usage(0);
    if (!strcmp(argv[i], "--version")) {
      /* the toolchain's version: sigc, sigil, sigld and sigcc print the same one */
      printf("sigcc 0.1 (Sigma C frontend; amd64 arm64 rv64)\n");
      exit(0);
    }

    if (!strcmp(argv[i], "-o")) {
      opt_o = argv[++i];
      continue;
    }

    if (!strncmp(argv[i], "-o", 2)) {
      opt_o = argv[i] + 2;
      continue;
    }

    if (!strcmp(argv[i], "-S"))
      continue;

    if (!strcmp(argv[i], "-c")) {
      opt_c = true;
      continue;
    }

    if (!strcmp(argv[i], "-fcommon")) {
      opt_fcommon = true;
      continue;
    }

    if (!strcmp(argv[i], "-fno-common")) {
      opt_fcommon = false;
      continue;
    }

    if (!strcmp(argv[i], "-E")) {
      opt_E = true;
      continue;
    }

    if (!strcmp(argv[i], "-I")) {
      strarray_push(&include_paths, argv[++i]);
      continue;
    }

    if (!strncmp(argv[i], "-I", 2)) {
      strarray_push(&include_paths, argv[i] + 2);
      continue;
    }

    if (!strcmp(argv[i], "-D")) {
      define(argv[++i]);
      continue;
    }

    if (!strncmp(argv[i], "-D", 2)) {
      define(argv[i] + 2);
      continue;
    }

    if (!strcmp(argv[i], "-U")) {
      undef_macro(argv[++i]);
      continue;
    }

    if (!strncmp(argv[i], "-U", 2)) {
      undef_macro(argv[i] + 2);
      continue;
    }

    if (!strcmp(argv[i], "-include")) {
      strarray_push(&opt_include, argv[++i]);
      continue;
    }

    if (!strcmp(argv[i], "-x")) {
      opt_x = parse_opt_x(argv[++i]);
      continue;
    }

    if (!strncmp(argv[i], "-x", 2)) {
      opt_x = parse_opt_x(argv[i] + 2);
      continue;
    }

    if (!strcmp(argv[i], "-M")) {
      opt_M = true;
      continue;
    }

    if (!strcmp(argv[i], "-MF")) {
      opt_MF = argv[++i];
      continue;
    }

    if (!strcmp(argv[i], "-MP")) {
      opt_MP = true;
      continue;
    }

    if (!strcmp(argv[i], "-MT")) {
      if (opt_MT == NULL)
        opt_MT = argv[++i];
      else
        opt_MT = format("%s %s", opt_MT, argv[++i]);
      continue;
    }

    if (!strcmp(argv[i], "-MD")) {
      opt_MD = true;
      continue;
    }

    if (!strcmp(argv[i], "-MQ")) {
      if (opt_MT == NULL)
        opt_MT = quote_makefile(argv[++i]);
      else
        opt_MT = format("%s %s", opt_MT, quote_makefile(argv[++i]));
      continue;
    }

    if (!strcmp(argv[i], "-MMD")) {
      opt_MD = opt_MMD = true;
      continue;
    }

    // -fpic/-fPIC/-fpie/-fPIE: position-independent objects (sigil --pic):
    // data and thread-locals another module defines go through the GOT
    if (!strcmp(argv[i], "-fpic") || !strcmp(argv[i], "-fPIC")) {
      opt_fpic = true;
      continue;
    }
    // C's aliasing rule (sigil --strict-aliasing), on from -O2 as in GCC
    if (!strcmp(argv[i], "-fno-strict-aliasing")) {
      opt_strict_aliasing = 0;
      continue;
    }
    if (!strcmp(argv[i], "-fstrict-aliasing")) {
      opt_strict_aliasing = 1;
      continue;
    }

    if (!strcmp(argv[i], "-fpie") || !strcmp(argv[i], "-fPIE")) {
      opt_fpie = true;
      continue;
    }
    if (!strcmp(argv[i], "-fno-pic") || !strcmp(argv[i], "-fno-PIC") ||
        !strcmp(argv[i], "-fno-pie") || !strcmp(argv[i], "-fno-PIE")) {
      opt_fpic = opt_fpie = false;
      continue;
    }

    if (!strcmp(argv[i], "-cc1-input")) {
      base_file = argv[++i];
      continue;
    }

    if (!strcmp(argv[i], "-cc1-output")) {
      output_file = argv[++i];
      continue;
    }

    if (!strcmp(argv[i], "-idirafter")) {
      strarray_push(&idirafter, argv[++i]);
      continue;
    }

    if (!strcmp(argv[i], "-hashmap-test")) {
      hashmap_test();
      exit(0);
    }

    if (!strcmp(argv[i], "--emit-decls")) {
      opt_emit_decls = true;
      continue;
    }

    if (!strncmp(argv[i], "--sigil-target=", 15)) {
      opt_sigil_target = argv[i] + 15;
      continue;
    }

    if (!strncmp(argv[i], "--ctx-query=", 12)) {
      opt_ctx_query = argv[i] + 12;
      continue;
    }

    if (!strncmp(argv[i], "--sigil-prefix=", 15)) {
      opt_sigil_prefix = argv[i] + 15;
      continue;
    }

    // -g and -O select sigil's debug output and optimization level when
    // sigcc writes the object (-c); otherwise sigcc's sigIL is unaffected.
    if (!strncmp(argv[i], "-g", 2)) {
      opt_g = strcmp(argv[i], "-g0") != 0;
      continue;
    }
    if (!strncmp(argv[i], "-O", 2)) {
      opt_olevel = argv[i];
      continue;
    }

    if (!strcmp(argv[i], "-ansi") || !strcmp(argv[i], "-std=c89") ||
        !strcmp(argv[i], "-std=c90") || !strcmp(argv[i], "-std=gnu89") ||
        !strcmp(argv[i], "-std=gnu90") || !strcmp(argv[i], "-std=iso9899:1990")) {
      opt_c89 = true;
      undef_macro("__STDC_VERSION__"); // defined before the options are read
      continue;
    }

    if (!strcmp(argv[i], "-fwrapv") || !strcmp(argv[i], "-fno-strict-overflow")) {
      opt_fwrapv = true;
      continue;
    }

    // a*b + c within one expression as a fused multiply-add: C's default
    // ("fast" would also fuse across statements; it gets the same)
    if (!strncmp(argv[i], "-ffp-contract=", 14)) {
      opt_fp_contract = strcmp(argv[i] + 14, "off") != 0;
      continue;
    }

    // These options are ignored for now.
    if (!strncmp(argv[i], "-W", 2) ||
        !strncmp(argv[i], "-std=", 5) ||
        !strcmp(argv[i], "-pthread") ||
        !strcmp(argv[i], "-ffreestanding") ||
        !strcmp(argv[i], "-fno-builtin") ||
        !strcmp(argv[i], "-fno-omit-frame-pointer") ||
        !strcmp(argv[i], "-fno-stack-protector") ||
        !strcmp(argv[i], "-m64") ||
        !strcmp(argv[i], "-mno-red-zone") ||
        !strcmp(argv[i], "-w"))
      continue;

    if (argv[i][0] == '-' && argv[i][1] != '\0')
      error("unknown argument: %s", argv[i]);

    strarray_push(&input_paths, argv[i]);
  }

  for (int i = 0; i < idirafter.len; i++)
    strarray_push(&include_paths, idirafter.data[i]);

  if (opt_ctx_query) {
    configure_sigil_target();
    exit(ctx_query(opt_ctx_query));
  }

  if (input_paths.len == 0)
    error("no input files");

  configure_sigil_target();

  // -E implies that the input is the C macro language.
  if (opt_E)
    opt_x = FILE_C;
}

static FILE *open_file(char *path) {
  if (!path || strcmp(path, "-") == 0)
    return stdout;

  FILE *out = fopen(path, "w");
  if (!out)
    error("cannot open output file: %s: %s", path, strerror(errno));
  return out;
}

static bool endswith(char *p, char *q) {
  int len1 = strlen(p);
  int len2 = strlen(q);
  return (len1 >= len2) && !strcmp(p + len1 - len2, q);
}

// Replace file extension
static char *replace_extn(char *tmpl, char *extn) {
  char *filename = basename(strdup(tmpl));
  char *dot = strrchr(filename, '.');
  if (dot)
    *dot = '\0';
  return format("%s%s", filename, extn);
}

static void cleanup(void) {
  if (temporary_sigil_file) {
    unlink(temporary_sigil_file);
    free(temporary_sigil_file);
    temporary_sigil_file = NULL;
  }
  if (temporary_sigil_dir) {
    rmdir(temporary_sigil_dir);
    free(temporary_sigil_dir);
    temporary_sigil_dir = NULL;
  }
}

// Inside sig (the single-binary toolchain, sigma/sig): runs argv in the
// forked child when it names a tool linked into sig's image, never returning;
// absent (weak) in a standalone sigcc.
void sig_tool_child(char **argv, const char *env) __attribute__((weak));

static void run_subprocess(char **argv) {
  // If -### is given, dump the subprocess's command line.
  if (opt_hash_hash_hash) {
    fprintf(stderr, "%s", argv[0]);
    for (int i = 1; argv[i]; i++)
      fprintf(stderr, " %s", argv[i]);
    fprintf(stderr, "\n");
  }

  if (fork() == 0) {
    // Child process. Run a new command.
    if (sig_tool_child)
      sig_tool_child(argv, NULL);
    execvp(argv[0], argv);
    zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "cannot run %s: %s", argv[0], strerror(errno));
    _exit(1);
  }

  // Wait for the child process to finish.
  int status;
  while (wait(&status) > 0);
  if (WIFSIGNALED(status))
    zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "%s %s crashed: %s", argv[0],
                argv[1] ? argv[1] : "", strsignal(WTERMSIG(status)));
  if (status != 0)
    exit(1);
}

// Returns true if a given file exists.
bool file_exists(char *path) {
  struct stat st;
  return !stat(path, &st);
}

static char *find_sigil(char *argv0) {
  char *env = getenv("SIGIL");
  if (env && *env)
    return env;

  char *bindir = dirname(strdup(argv0));
  char *sibling = format("%s/sigil", bindir);
  // inside sig the sibling is sig's own sigil, file or not
  if (sig_tool_child || file_exists(sibling))
    return sibling;
  if (file_exists("build/sigil"))
    return "build/sigil";
  return "sigil";
}

static void run_cc1(int argc, char **argv, char *input, char *output) {
  char **args = calloc(argc + 10, sizeof(char *));
  memcpy(args, argv, argc * sizeof(char *));
  args[argc++] = "-cc1";

  if (input) {
    args[argc++] = "-cc1-input";
    args[argc++] = input;
  }

  if (output) {
    args[argc++] = "-cc1-output";
    args[argc++] = output;
  }

  run_subprocess(args);
}

// Print tokens to stdout. Used for -E.
static void print_tokens(Token *tok) {
  FILE *out = open_file(opt_o ? opt_o : "-");

  int line = 1;
  for (; tok->kind != TK_EOF; tok = tok->next) {
    if (line > 1 && tok->at_bol)
      fprintf(out, "\n");
    if (tok->has_space && !tok->at_bol)
      fprintf(out, " ");
    fprintf(out, "%.*s", tok->len, tok->loc);
    line++;
  }
  fprintf(out, "\n");
}

static bool in_std_include_path(char *path) {
  for (int i = 0; i < std_include_paths.len; i++) {
    char *dir = std_include_paths.data[i];
    int len = strlen(dir);
    if (strncmp(dir, path, len) == 0 && path[len] == '/')
      return true;
  }
  return false;
}

// If -M options is given, the compiler write a list of input files to
// stdout in a format that "make" command can read. This feature is
// used to automate file dependency management.
static void print_dependencies(void) {
  char *path;
  if (opt_MF)
    path = opt_MF;
  else if (opt_MD)
    path = replace_extn(opt_o ? opt_o : base_file, ".d");
  else if (opt_o)
    path = opt_o;
  else
    path = "-";

  FILE *out = open_file(path);
  if (opt_MT)
    fprintf(out, "%s:", opt_MT);
  else
    fprintf(out, "%s:", quote_makefile(replace_extn(base_file, ".o")));

  File **files = get_input_files();

  for (int i = 0; files[i]; i++) {
    if (opt_MMD && in_std_include_path(files[i]->name))
      continue;
    fprintf(out, " \\\n  %s", files[i]->name);
  }

  fprintf(out, "\n\n");

  if (opt_MP) {
    for (int i = 1; files[i]; i++) {
      if (opt_MMD && in_std_include_path(files[i]->name))
        continue;
      fprintf(out, "%s:\n\n", quote_makefile(files[i]->name));
    }
  }
}

static Token *must_tokenize_file(char *path) {
  Token *tok = tokenize_file(path);
  if (!tok)
    error("%s: %s", path, strerror(errno));
  return tok;
}

static Token *append_tokens(Token *tok1, Token *tok2) {
  if (!tok1 || tok1->kind == TK_EOF)
    return tok2;

  Token *t = tok1;
  while (t->next->kind != TK_EOF)
    t = t->next;
  t->next = tok2;
  return tok1;
}

static void cc1(void) {
  Token *tok = NULL;

  // The builtin types (__builtin_va_list), ahead of every -include
  char *builtins = search_include_paths("__sigcc_builtins.h");
  if (builtins)
    tok = must_tokenize_file(builtins);

  // Process -include option
  for (int i = 0; i < opt_include.len; i++) {
    char *incl = opt_include.data[i];

    char *path;
    if (file_exists(incl)) {
      path = incl;
    } else {
      path = search_include_paths(incl);
      if (!path)
        error("-include: %s: %s", incl, strerror(errno));
    }

    Token *tok2 = must_tokenize_file(path);
    tok = append_tokens(tok, tok2);
  }

  // Tokenize and parse.
  Token *tok2 = must_tokenize_file(base_file);
  tok = append_tokens(tok, tok2);
  tok = preprocess(tok);

  // If -M or -MD are given, print file dependencies.
  if (opt_M || opt_MD) {
    print_dependencies();
    if (opt_M)
      return;
  }

  // If -E is given, print out preprocessed C code as a result.
  if (opt_E) {
    print_tokens(tok);
    return;
  }

  Obj *prog = parse(tok);

  // Dump the declarations instead of compiling (--emit-decls).
  if (opt_emit_decls) {
    FILE *out = open_file(output_file);
    emit_decls(out, opt_sigil_target ? opt_sigil_target : default_sigil_target());
    if (out != stdout)
      fclose(out);
    return;
  }

  // Lower to sigIL text (sigcc, Sigma book 26.4.2).
  FILE *out = open_file(output_file);
  sigil_codegen(prog, out);
  if (out != stdout)
    fclose(out);
}

static FileType get_file_type(char *filename) {
  if (opt_x != FILE_NONE)
    return opt_x;

  if (endswith(filename, ".a"))
    return FILE_AR;
  if (endswith(filename, ".so"))
    return FILE_DSO;
  if (endswith(filename, ".o"))
    return FILE_OBJ;
  if (endswith(filename, ".c"))
    return FILE_C;
  if (endswith(filename, ".s"))
    return FILE_ASM;

  error("<command line>: unknown file extension: %s", filename);
}

int main(int argc, char **argv) {
  atexit(cleanup);
  init_macros();
  parse_args(argc, argv);

  if (opt_cc1) {
    add_default_include_paths(argv[0]);
    cc1();
    return 0;
  }

  if (input_paths.len > 1 && opt_o && (opt_E || opt_M))
    error("cannot specify '-o' with '-E' or '-M' with multiple files");
  if (input_paths.len > 1 && opt_o && opt_c)
    error("cannot specify '-o' with '-c' and multiple input files");
  if (opt_c && (opt_E || opt_M || opt_emit_decls))
    error("-c cannot be combined with preprocessing, dependency-only, or declaration-emission modes");

  for (int i = 0; i < input_paths.len; i++) {
    char *input = input_paths.data[i];

    char *output;
    if (opt_o)
      output = opt_o;
    else if (opt_c)
      output = replace_extn(input, ".o");
    else
      output = replace_extn(input, opt_emit_decls ? ".decls" : ".sigil");

    FileType type = get_file_type(input);
    if (type != FILE_C)
      error("%s: sigcc compiles C only", input);

    // Preprocess only, or compile C to sigIL text / a native ELF object.
    if (opt_E || opt_M)
      run_cc1(argc, argv, input, NULL);
    else if (opt_c) {
      char *tmpdir = getenv("TMPDIR");
      if (!tmpdir || !*tmpdir)
        tmpdir = "/tmp";
      temporary_sigil_dir = format("%s/sigcc.XXXXXX", tmpdir);
      if (!mkdtemp(temporary_sigil_dir))
        error("cannot create temporary SigIL directory: %s", strerror(errno));
      temporary_sigil_file = format("%s/module.sigil", temporary_sigil_dir);

      run_cc1(argc, argv, input, temporary_sigil_file);

      char *target = opt_sigil_target ? opt_sigil_target : default_sigil_target();
      char *sigil_target = !strcmp(target, "amd64") ? "amd64_sysv" : target;
      char *sigil_args[16];
      int na = 0;
      sigil_args[na++] = find_sigil(argv[0]);
      sigil_args[na++] = "-t";
      sigil_args[na++] = sigil_target;
      if (opt_g)
        sigil_args[na++] = "-g";
      if (opt_olevel) {
        /* sigil knows -O0..-O2; -O3/-Os/-Oz map to its highest level */
        char c = opt_olevel[2];
        sigil_args[na++] = c == '0' ? "-O0" : c == '1' ? "-O1" : "-O2";
      }
      // -fpic/-fPIC: code for shared libraries (general-dynamic TLS);
      // -fpie/-fPIE: code for executables (initial-exec TLS)
      // strict aliasing unless asked otherwise, or below -O2 (sigil's
      // default level is -O2)
      if (opt_strict_aliasing == 1 ||
          (opt_strict_aliasing < 0 && !(opt_olevel && (opt_olevel[2] == '0' || opt_olevel[2] == '1'))))
        sigil_args[na++] = "--strict-aliasing";
      if (opt_fpic)
        sigil_args[na++] = "--pic=shared";
      else if (opt_fpie)
        sigil_args[na++] = "--pic";
      sigil_args[na++] = "--object";
      sigil_args[na++] = "-o";
      sigil_args[na++] = output;
      sigil_args[na++] = temporary_sigil_file;
      sigil_args[na] = NULL;
      run_subprocess(sigil_args);
      cleanup();
    } else
      run_cc1(argc, argv, input, output);
  }
  return 0;
}
