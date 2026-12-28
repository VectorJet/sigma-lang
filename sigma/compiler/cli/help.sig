/*
 * compiler/cli/help.sig — the public command and option reference for sigc.
 *
 * `sigc help` lists commands. `sigc --help` lists every public flag, grouped
 * by command. A command followed by `--help` prints only its own reference.
 */

use[SYS_IOCTL from defs];
use[drv_plain, drv_tty, drv_utf8 from sigma::compiler::driver::driver];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_mem,
    buf_new,
    buf_sgr,
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_syscall,
    mem_eq,
    out_buf,
    from rt
];

/*
 * ── layout ──────────────────────────────────────────────────────────────
 *
 * Help text is written as plain lines and laid out here, so every screen
 * looks the same:
 *   heading          COMPILE, BUILD (`sigc --build`)    bold
 *   entry            "  LEFT  description"              LEFT bold, the
 *                    description at the screen's column (hl_col), on the
 *                    next line when LEFT is too wide for it
 *   usage            "usage: ..." / "       sigc ..."  "usage:" bold,
 *                    wrapped under the command, never inside [...] or <...>
 *   anything else    wrapped, a leading "sigc" bold
 * On a terminal lines wrap at its width; piped, they are left whole.
 */

mut G_hl_col: i64   = 26; // where descriptions start
mut G_hl_width: i64 = 0;  // stderr's columns; 0 until asked, -1 when not a terminal

func hl_col[c: i64] {
    set G_hl_col = c;
}

func hl_width[] return[i64] {
    @unsafe {
        if[G_hl_width == 0] {
            mut ws: array[u8, 8];
            set G_hl_width = 0 -% 1;
            if[fe_syscall[SYS_IOCTL, cstr_at[2], 21523, bitcast[addr[ws[0]], i64], 0, 0] == 0] {
                expr c = (ws[2] as i64) | ((ws[3] as i64) << 8);
                if[c >= 40] {
                    set G_hl_width = c;
                };
            };
        };
        return G_hl_width;
    };
}

func hl_spaces[b: i64, k: i64] {
    mut i: i64 = 0;
    limit[i < k][i +%= 1] {
        buf_byte[b, 32];
    };
}

// s[0 until n] from column `at`, wrapped at spaces outside [...] and <...>
// so no line passes the width (a piece too long for any line stays whole);
// later lines start at column `indent`
func hl_wrap[b: i64, s: i64, n: i64, at: i64, indent: i64] {
    expr w = hl_width[];
    if[w < 0 || at +% n <= w] {
        buf_mem[b, s, n];
        return;
    };
    mut col: i64   = at;
    mut start: i64 = 0;
    limit[start < n] {
        // the longest piece from start that fits, ending at a free space
        mut brk: i64   = 0 -% 1;
        mut depth: i64 = 0;
        mut k: i64     = start;
        limit[k < n && (col +% (k -% start) <= w || brk < 0)][k +%= 1] {
            expr c = byte_at[s, k];
            if[c == 91 || c == 60] {
                set depth +%= 1;
            } elif[(c == 93 || c == 62) && depth > 0] {
                set depth -%= 1;
            } elif[c == 32 && depth == 0 && k > start] {
                set brk = k;
            };
        };
        if[k >= n && col +% (n -% start) <= w || brk < 0] {
            buf_mem[b, s +% start, n -% start];
            return;
        };
        buf_mem[b, s +% start, brk -% start];
        buf_byte[b, 10];
        hl_spaces[b, indent];
        set col   = indent;
        set start = brk;
        limit[start < n && byte_at[s, start] == ' ' as i64][start +%= 1] {
        };
    };
}

func hl_bold[b: i64, s: i64, n: i64] {
    buf_sgr[b, 2, 1];
    buf_mem[b, s, n];
    buf_sgr[b, 2, 0];
}

/*
 * sig (cli/sig.sig, the toolchain in one executable) prints this help as
 * its own: "sigc" as a word becomes "sig", and the commands list the tools
 * linked into it.
 */
mut G_hl_sig: i64 = 0;

export func cli_help_as_sig[] {
    set G_hl_sig = 1;
}

func hl_word_byte[c: i64] return[i64] {
    return ((c >= 'a' as i64 && c <= 'z' as i64) || (c >= 'A' as i64 && c <= 'Z' as i64) || (c >= '0' as i64 && c <= '9' as i64) || c == '_' as i64 || c == '-' as i64 || c == '/' as i64) as i64;
}

// s with each word "sigc" as "sig"
func hl_as_sig[s: i64] return[i64] {
    expr n     = cstr_len[cstr_at[s]];
    expr b     = buf_new[n +% 1];
    mut i: i64 = 0;
    limit[i < n] {
        if[i +% 4 <= n && mem_eq[s +% i, 4, "sigc", 4] == 1 && (i == 0 || hl_word_byte[byte_at[s, i -% 1]] == 0) && (i +% 4 == n || hl_word_byte[byte_at[s, i +% 4]] == 0)] {
            buf_cstr[b, "sig"];
            set i +%= 4;
        } else {
            buf_byte[b, byte_at[s, i]];
            set i +%= 1;
        };
    };
    buf_byte[b, 0];
    return buf_data[b];
}

// one line (or a few, ending in newlines) of help on stderr
func hl[s_text: cstr] {
    mut s = cstr_addr[s_text];
    if[G_hl_sig == 1] {
        set s = hl_as_sig[s];
    };
    expr b     = buf_new[256];
    mut n      = cstr_len[cstr_at[s]];
    mut i: i64 = 0;
    limit[i < n && byte_at[s, i] == '\n' as i64][i +%= 1] {
        buf_byte[b, 10];
    };
    mut tail: i64 = 0; // trailing newlines
    limit[n > i && byte_at[s, n -% 1] == '\n' as i64][n -%= 1] {
        set tail +%= 1;
    };
    expr c0 = byte_at[s, i];
    expr c1 = byte_at[s, i +% 1];
    if[c0 >= 65 && c0 <= 90 && c1 >= 65 && c1 <= 90] {
        buf_sgr[b, 2, 1];
        hl_wrap[b, s +% i, n -% i, 0, 0];
        buf_sgr[b, 2, 0];
    } elif[mem_eq[s +% i, 6, "usage:", 6] == 1] {
        hl_bold[b, s +% i, 6];
        hl_wrap[b, s +% i +% 6, n -% i -% 6, 6, 7];
    } elif[mem_eq[s +% i, 12, "       sigc ", 12] == 1] {
        hl_wrap[b, s +% i, n -% i, 0, 12];
    } elif[mem_eq[s +% i, 11, "       sig ", 11] == 1] {
        hl_wrap[b, s +% i, n -% i, 0, 11];
    } elif[c0 == 32 && c1 == 32 && byte_at[s, i +% 2] != ' ' as i64] {
        // "  LEFT  description": LEFT ends at the first double space
        expr l = i +% 2;
        mut k  = l;
        limit[k +% 1 < n && !(byte_at[s, k] == ' ' as i64 && byte_at[s, k +% 1] == ' ' as i64)][k +%= 1] {
        };
        if[k +% 1 >= n] {
            // no description: a continuation line
            buf_cstr[b, "  "];
            hl_wrap[b, s +% l, n -% l, 2, 4];
        } else {
            mut d = k;
            limit[d < n && byte_at[s, d] == ' ' as i64][d +%= 1] {
            };
            // a narrow terminal stacks the description under LEFT
            mut col = G_hl_col;
            if[hl_width[] > 0 && hl_width[] -% col < 24] {
                set col = 6;
            };
            buf_cstr[b, "  "];
            hl_bold[b, s +% l, k -% l];
            if[2 +% (k -% l) +% 2 > col] {
                buf_byte[b, 10];
                hl_spaces[b, col];
            } else {
                hl_spaces[b, col -% 2 -% (k -% l)];
            };
            hl_wrap[b, s +% d, n -% d, col, col];
        };
    } elif[mem_eq[s +% i, 5, "sigc ", 5] == 1] {
        hl_bold[b, s +% i, 4];
        hl_wrap[b, s +% i +% 4, n -% i -% 4, 4, 0];
    } elif[mem_eq[s +% i, 4, "sig ", 4] == 1] {
        hl_bold[b, s +% i, 3];
        hl_wrap[b, s +% i +% 3, n -% i -% 3, 3, 0];
    } else {
        hl_wrap[b, s +% i, n -% i, 0, 0];
    };
    mut t: i64 = 0;
    limit[t < tail][t +%= 1] {
        buf_byte[b, 10];
    };
    out_buf[2, b];
}

export func cli_help_commands[status: i64] return[i64] {
    hl_col[19];
    hl["Usage: sigc [command] [options]\n"];
    hl["       sigc [options] <file.sig> ...\n\n"];
    hl["Commands:\n\n"];
    hl["  init             Start a new package (--lib for a library)\n"];
    hl["  build            Build the project (--lib: package a library)\n"];
    hl["  run              Build a script or program and run it\n"];
    hl["  repl             Start the SigScript REPL\n"];
    hl["  test             Run the project's test program\n\n"];
    hl["  fmt              Reformat Sigma source into canonical form\n"];
    hl["  nit              Lint Sigma source\n"];
    hl["  decl             Inspect or translate declarations\n"];
    hl["  explain          Explain a code, lint, concept, file or declaration\n"];
    hl["  doc              Generate documentation pages\n\n"];
    hl["  cache            Manage the build cache: stats, gc, clean, verify\n"];
    hl["  env              Print the toolchain's paths (--json for editors)\n"];
    hl["  targets          List the target architectures\n"];
    hl["  version          Print the version number\n"];
    hl["  help             Print this help, or a command's usage\n\n"];
    if[G_hl_sig == 1] {
        hl["Tools:\n\n"];
        hl["  cc               Compile C (sigcc: C to sigIL or an object)\n"];
        hl["  ld               Link objects and archives (sigld)\n"];
        hl["  sigil            Compile sigIL to assembly or an object\n\n"];
    };
    hl["General Options:\n\n"];
    hl["  -h, --help       Print the complete flag reference\n"];
    hl["  --version        Print version number and exit\n"];
    hl["  --build          Run a build file (build.sig or a directory)\n"];
    hl["  --tokens         Print the token stream\n"];
    hl["  --ast            Print the syntax tree\n"];
    hl["  --parse          Parse only, report syntax errors\n"];
    return status;
}

// sigc --version: sigc, sigil, sigld and sigcc print the same version
// on a UTF-8 terminal the version sits beside a four-row letter; piped or
// plain, it is the one line scripts parse
func cli_version_art[] return[i64] {
    if[drv_tty[1] == 0 || drv_utf8[] == 0 || drv_plain[] == 1] {
        return 0;
    };
    expr b = buf_new[512];
    if[G_hl_sig == 1] {
        buf_cstr[b, " ▀ ▀▀▀▜\n  ▀▄      sig 0.2\n  ▄▀      Sigma toolchain: compiler, sigcc, sigil, sigld\n"];
    } else {
        buf_cstr[b, " ▀ ▀▀▀▜\n  ▀▄      sigc 0.2\n  ▄▀      Sigma compiler\n"];
    };
    buf_cstr[b, " ▄▄▄▄▄▟\n"];
    out_buf[1, b];
    return 1;
}

export func cli_version[] return[i64] {
    if[cli_version_art[] == 1] {
        return 0;
    };
    if[G_hl_sig == 1] {
        hl["sig 0.2 (Sigma toolchain: compiler, sigcc, sigil, sigld)\n"];
        return 0;
    };
    hl["sigc 0.2 (Sigma compiler)\n"];
    return 0;
}

export func cli_help_flags[] return[i64] {
    hl_col[26];
    hl["sigc — complete flag reference\n\n"];
    hl["COMPILE\n"];
    hl["  -t, --target ARCH       target: amd64, arm64 or rv64\n"];
    hl["  -o PATH                 output executable or sigIL file\n"];
    hl["  -O0 | -O1 | -O2         optimization level\n"];
    hl["  -g                      include debug information\n"];
    hl["  -S                      stop after emitting sigIL\n"];
    hl["  -L DIR                  add a module and linker search directory\n"];
    hl["  -l NAME                 link a library\n"];
    hl["  --lib MANIFEST          use a Sigma library manifest\n"];
    hl["  --runtime none          omit the Sigma runtime\n"];
    hl["  --entry SYMBOL          set the program entry symbol\n"];
    hl["  --freestanding          compile without hosted runtime assumptions\n"];
    hl["  --link                  force a link step\n"];
    hl["  --libc | --no-libc      enable or omit the C library\n"];
    hl["  --dynamic | --pie       dynamic or position-independent executable\n"];
    hl["  --shared                build a shared library\n"];
    hl["  --pic-shared            compile for a shared library, not linked here\n"];
    hl["  --linker=sigld|cc       select the linker\n"];
    hl["  --rpath DIR             add a runtime library search path\n"];
    hl["  --dynamic-linker PATH   set the ELF interpreter\n"];
    hl["  --script PATH           use a linker script\n"];
    hl["  --section NAME=ADDR     place a section at an address\n"];
    hl["  --root DIR              set the project root\n"];
    hl["  --profile MODE          the level and debug information of a build mode:\n"];
    hl["                          debug, release, size or profile ([profile.MODE])\n"];
    hl["  --no-settings           ignore SIGMA.toml's settings but mode, target, optimize\n"];
    hl["  --keep                  keep intermediate files\n"];
    hl["  -j N                    run up to N module jobs at once\n"];
    hl["  -v                      report module cache hits and misses\n"];
    hl["\nCOMPILER MODES\n"];
    hl["  --whole                 compile the whole program in one process\n"];
    hl["  --library               compile as a library\n"];
    hl["  --test                  build the root's std::test harness\n"];
    hl["  --harness FUNCTION      use a custom test harness\n"];
    hl["  --tokens                print the token stream\n"];
    hl["  --ast                   print the parsed syntax tree\n"];
    hl["  --parse                 parse without semantic analysis\n"];
    hl["  --fragment              parse a source fragment\n"];
    hl["  --fix [--maybe]         apply available diagnostic fixes\n"];
    hl["  --nit                   run lint checks during compilation\n"];
    hl["  --nit-level NAME=LEVEL  set a lint level for a compile\n"];
    hl["  --explain CODE          show a diagnostic's explanation\n"];
    hl["  -Z MODE                 set a compiler check or diagnostic mode\n"];
    hl["  -C OPTION               set a code-generation option\n"];
    hl["  --deps PATH             write the compile dependency list\n"];
    hl["  --header NAME PATH      add a preprocessed C header\n"];
    hl["\nBUILD (`sigc build`, `sigc --build`)\n"];
    hl["  --build                 run a build file or project directory\n"];
    hl["  --force                 rebuild targets regardless of cache state\n"];
    hl["  --plan                  print the build plan without executing it\n"];
    hl["\nTEST (`sigc test`)\n"];
    hl["  ./tests.sig or ./test.sig is the project's test program; without one,\n"];
    hl["  std's default driver runs the TESTS.toml suites. The arguments go to\n"];
    hl["  that program:\n"];
    hl["  -j N                    run up to N tests at once\n"];
    hl["  --filter S              only the tests whose name contains S\n"];
    hl["  --list                  print the test names, run nothing\n"];
    hl["  -q                      print failures and the summary only\n"];
    hl["  --fix-check             (this repository's fixtures) recompile after each fix\n"];
    hl["  --targets ARCH,...      (this repository's fixtures) test on these targets\n"];
    hl["\nFORMAT (`sigc fmt`)\n"];
    hl["  --check                 report files that need formatting\n"];
    hl["  -l, --list              list files that need formatting\n"];
    hl["  --diff, -d              print a unified diff\n"];
    hl["  --stdin, -              format standard input\n"];
    hl["  --stdout                write formatted standard input to stdout\n"];
    hl["  -j N                    format up to N files at once\n"];
    hl["\nLINT (`sigc nit`)\n"];
    hl["  -A NAME                 allow a lint or group\n"];
    hl["  -W NAME                 warn on a lint or group\n"];
    hl["  -D NAME                 deny a lint or group\n"];
    hl["  -t ARCH                 set the target\n"];
    hl["  --root DIR              set the project root\n"];
    hl["  -L DIR                  add a module search directory\n"];
    hl["  -j N                    lint up to N files at once\n"];
    hl["  --pedantic              enable the pedantic lint group\n"];
    hl["  --deny-warnings         treat remaining warnings as errors\n"];
    hl["  --fix                   apply machine-applicable fixes\n"];
    hl["  --allow-dirty           permit fixes with a dirty git tree\n"];
    hl["  --list                  list all lints\n"];
    if[G_hl_sig == 1] {
        hl["\nTOOLS (each takes its own options; sig help TOOL)\n"];
        hl["  cc ARGS...              sigcc, the C compiler\n"];
        hl["  ld ARGS...              sigld, the linker\n"];
        hl["  sigil ARGS...           sigil, the sigIL backend\n"];
    };
    hl["\nDECLARATIONS (`sigc decl`)\n"];
    hl["  explain | declare | print | query | c | to-c\n"];
    hl["\nGENERAL\n"];
    hl["  -h, --help              show this complete flag reference\n"];
    hl["  sigc help [command]                         list commands or show command-specific help\n"];
    hl["\nINTERNAL FLAGS (used by build and separate-compilation drivers)\n"];
    hl["  --unit NAME --unit-root --unit-map FILE --unit-cache DIR --unit-key KEY\n"];
    hl["  --unit-progdir DIR --small-image --build-target --link-output PATH\n"];
    hl["  --file-cfg RULE --file-rule SETTING --kind-file PATH --provenance TEXT\n"];
    hl["  --internc-decl FILE\n"];
    return 0;
}

// One authoritative usage synopsis per command. status=0 for explicit help,
// status=2 when a caller is reporting malformed or incomplete arguments.
export func cli_usage[cmd_text: cstr, status: i64] return[i64] {
    expr cmd = cstr_addr[cmd_text];
    hl_col[11];
    if[cstr_eq[cmd, "compile"] == 1] {
        hl["usage: sigc <file.sig> [more.sig ...] [options]\n"];
        hl["       sigc --tokens | --ast [--fragment] | --parse <file.sig>\n"];
        return status;
    };
    if[cstr_eq[cmd, "build"] == 1 || cstr_eq[cmd, "--build"] == 1] {
        hl["usage: sigc build [target ...] [-j N] [--force] [--plan] [-v]\n"];
        hl["       sigc build --lib SRC -o DIR [--name N] [--dynamic] [--soversion V] [--only P]... [--exclude P]...\n"];
        hl["       sigc --build [build.sig | dir] [target ...]\n"];
        hl["  -v: end with a summary of what was built\n"];
        hl["  --lib: package SRC as a library: libN.a, libN.iface and libN.manifest (--dynamic: libN.so too)\n"];
        return status;
    };
    if[cstr_eq[cmd, "run"] == 1] {
        hl["usage: sigc run [--interp] <file.sigs | file.sig> [args...]\n"];
        return status;
    };
    if[cstr_eq[cmd, "test"] == 1] {
        hl["usage: sigc test [args...] [-j N] [--filter S] [--list] [-q] [-v]\n"];
        hl["       runs ./tests.sig (or ./test.sig), else std::test's default driver\n"];
        hl["  -v: end with a summary of what passed, failed and was slowest\n"];
        return status;
    };
    if[cstr_eq[cmd, "fmt"] == 1] {
        hl["usage: sigc fmt [--check | -l | --diff] [-j N] [paths...]\n"];
        hl["       sigc fmt [--check] --stdin (or -, or no paths): standard input to standard output\n"];
        return status;
    };
    if[cstr_eq[cmd, "nit"] == 1] {
        hl["usage: sigc nit [-A|-W|-D lint-or-group]... [-t ARCH] [--root DIR] [-L DIR] [-j N] [paths...]\n"];
        hl["       sigc nit [--pedantic] [--deny-warnings] [--fix [--allow-dirty]] [--list]\n"];
        return status;
    };
    if[cstr_eq[cmd, "cache"] == 1] {
        hl["usage: sigc cache stats  [--all] [dir]             sizes by part of each .sigma-cache\n"];
        hl["       sigc cache gc     [--all] [--dry-run] [dir] collect now ([build.cache] in SIGMA.toml)\n"];
        hl["       sigc cache clean  [--all] [--dry-run] [dir] remove caches no build is using\n"];
        hl["       sigc cache verify [--all] [dir]             check commit markers against members\n"];
        hl["  --all: every .sigma-cache below dir (default: dir's own)\n"];
        return status;
    };
    if[cstr_eq[cmd, "env"] == 1] {
        hl["usage: sigc env [--json]\n"];
        hl["  the toolchain's version, root, standard library and caches, and the host target\n"];
        hl["  --json: one JSON object, for editors and scripts\n"];
        return status;
    };
    if[cstr_eq[cmd, "targets"] == 1] {
        hl["usage: sigc targets [--json]\n"];
        hl["  the architectures -t accepts, with pointer width, ABI and C cross compiler\n"];
        return status;
    };
    if[cstr_eq[cmd, "init"] == 1] {
        hl["usage: sigc init [--lib] [--no-git] [NAME | .]\n"];
        hl["  a new package: build.sig, src/main.sig (--lib: src/lib.sig) and .gitignore\n"];
        hl["  NAME makes that directory; with none (or .) the working directory is the package\n"];
        hl["  outside a git work tree it runs git init too (--no-git: not)\n"];
        return status;
    };
    if[cstr_eq[cmd, "version"] == 1] {
        hl["usage: sigc version\n"];
        hl["  the version number alone (--version prints the banner)\n"];
        return status;
    };
    if[cstr_eq[cmd, "decl"] == 1] {
        hl["usage: sigc decl <verb> <text>\n"];
        hl["  explain  a Sigma declaration or type, in English\n"];
        hl["  declare  English (NAME as TYPE, function NAME taking ... returning ...), as Sigma\n"];
        hl["  print    a Sigma declaration as canonical Sigma\n"];
        hl["  query    the facts Zork reads from a Sigma declaration, one per line\n"];
        hl["  c        a C declaration, as Sigma\n"];
        hl["  to-c     a Sigma declaration, as C\n"];
        return status;
    };
    if[G_hl_sig == 1 && (cstr_eq[cmd, "cc"] == 1 || cstr_eq[cmd, "sigcc"] == 1)] {
        hl["usage: sig cc [-c | -E | -M] [-o out] [-O0..-O3] [-g] [-fpic | -fpie] [-I dir] [-D name[=v]] [--sigil-target=ARCH] file.c ...\n"];
        hl["  sigcc, Sigma's C compiler: C to sigIL (default) or, with -c, an ELF object through sigil\n"];
        return status;
    };
    if[G_hl_sig == 1 && (cstr_eq[cmd, "ld"] == 1 || cstr_eq[cmd, "sigld"] == 1)] {
        hl["usage: sig ld [-o out] [-e entry] [-T script] [--gc-sections] [-L dir] [-lname] [-dynamic] input.o ... lib.a ...\n"];
        hl["  sigld, Sigma's linker; sig ld with no arguments prints every option\n"];
        return status;
    };
    if[G_hl_sig == 1 && cstr_eq[cmd, "sigil"] == 1] {
        hl["usage: sig sigil [-t TARGET] [-O0..-O2] [-g] [--object] [-o out] file.sigil\n"];
        hl["  sigil, the sigIL backend: assembly on stdout, or an ELF object with --object; sig sigil -h lists every option\n"];
        return status;
    };
    if[cstr_eq[cmd, "explain"] == 1] {
        hl["usage: sigc explain [--md] [--all] <what>\n"];
        hl["  S009             a diagnostic code (or a lint: missing-docs)\n"];
        hl["  S009 --about F:L that report in the file F at line L, at length\n"];
        hl["  provenance       a language concept, from the book\n"];
        hl["  --concepts       every concept\n"];
        hl["  FILE.sig         a file: its header and every declaration\n"];
        hl["  FILE.sig::NAME   one declaration (Store::op for an op)\n"];
        hl["  std::uuid::v7    a std module, or one of its declarations\n"];
        hl["  'func f[...]'    a declaration written inline\n"];
        hl["  --facts FILE...  the record stream sigc doc builds pages from\n"];
        return status;
    };
    if[cstr_eq[cmd, "doc"] == 1] {
        hl["usage: sigc doc [paths...] [-o DIR] [--html] [--public] [--all] [--title T]\n"];
        hl["       runs ./doc.sig, else std::doc's default driver; exported declarations by default\n"];
        return status;
    };
    if[cstr_eq[cmd, "tokens"] == 1 || cstr_eq[cmd, "--tokens"] == 1] {
        hl["usage: sigc --tokens <file.sig>\n"];
        return status;
    };
    if[cstr_eq[cmd, "ast"] == 1 || cstr_eq[cmd, "--ast"] == 1] {
        hl["usage: sigc --ast [--fragment] <file.sig>\n"];
        return status;
    };
    if[cstr_eq[cmd, "parse"] == 1 || cstr_eq[cmd, "--parse"] == 1] {
        hl["usage: sigc --parse [--fragment] <file.sig>\n"];
        return status;
    };
    if[status == 0] {
        hl["sigc help: unknown command "];
        err_cstr[cmd_text];
        hl["\n\n"];
    };
    return cli_help_commands[2];
}

export func cli_help_command[cmd: i64] return[i64] {
    return cli_usage[cstr_at[cmd], 0];
}
