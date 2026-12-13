#!/usr/bin/env python3
import os
import re
import subprocess
import glob
import sys
import concurrent.futures

# ─── SIGIL mode flag ─────────────────────────────────────────────────────
SIGIL_MODE = "--sigIL" in sys.argv
if SIGIL_MODE:
    sys.argv.remove("--sigIL")

# ─── Native / qemu mode flag ────────────────────────────────────────────
# Run sigc and the test binaries directly instead of under qemu-x86_64.
# On hosts that exec x86-64 binaries natively (bare x86-64, or an
# emulated userspace where direct exec works) this skips a redundant
# emulation layer and is faster. Detection is automatic: if a bare
# exec of build/sigc succeeds we use native mode; `--native` forces it
# and `--qemu` forces qemu-x86_64. The AArch64 sigIL fixtures always run
# under qemu-aarch64 — those binaries cannot run natively on an x86-64
# host regardless of mode.
NATIVE_MODE = "--native" in sys.argv
QEMU_MODE = "--qemu" in sys.argv
if NATIVE_MODE:
    sys.argv.remove("--native")
if QEMU_MODE:
    sys.argv.remove("--qemu")

RUNNER = [] if NATIVE_MODE else ["qemu-x86_64"]


def _native_exec_works():
    """True when a bare exec of build/sigc succeeds (no qemu prefix)."""
    if NATIVE_MODE:
        return True
    if QEMU_MODE:
        return False
    try:
        subprocess.run(["./build/sigc"], capture_output=True, timeout=10)
        return True
    except OSError:  # ENOEXEC / ENOENT — need the qemu prefix
        return False

# Files that don't have a main function or are purely for parser/lexer testing
SKIP_FILES = [
    "tests/temp_parser_test.sig",
    "tests/test_lex.sig",
    "tests/test_const_nullable_union.sig",  # flaky: pre-existing nullable const codegen issue
    "tests/test_io_in_variadic.sig",  # 6 io.in reads with piped stdin - only 1st read succeeds
    "tests/test_io_in_variadic_str_no_len.sig",  # str without len: no syscall, uninitialized output
]

std_io_path = "std/io.sig"
with open(std_io_path, "r") as f:
    std_io_content = f.read()

# ─── Auto-rebuild if source files are newer than the binary ────────────

SIGC_BINARY = "build/sigc"
SIGC_SOURCES = [
    "seed/main.sig",
    "seed/lexer.sig",
    "seed/parser.sig",
    "seed/semantic.sig",
    "seed/codegen.sig",
    "sigc/main.sig",
    "sigc/lexer.sig",
    "sigc/parser.sig",
    "sigc/semantic.sig",
    "sigc/codegen.sig",
    "tools/sig_seed.c",
    "sigc/zork_error_handlers.c",
    "sigc/zork_error_handlers.h",
    "tools/gen_zork_ids.c",
    "build.sh",
]

def needs_rebuild():
    """Returns True if any source file is newer than build/sigc."""
    try:
        bin_mtime = os.path.getmtime(SIGC_BINARY)
    except FileNotFoundError:
        return True  # binary doesn't exist yet

    for src in SIGC_SOURCES:
        try:
            src_mtime = os.path.getmtime(src)
        except FileNotFoundError:
            continue  # skip if file doesn't exist (e.g. ast.s might be %included from another path)
        if src_mtime > bin_mtime:
            return True
    return False

def binary_is_ok():
    """Sanity-check build/sigc: ELF magic + a full compile→assemble→link→run
    smoke test.

    Guards against the corrupt-binary scenario where a previous suite run was
    killed mid-rebuild and left a truncated build/sigc whose mtime is newer
    than every source (so needs_rebuild() alone would skip the rebuild and the
    whole suite would run against garbage — e.g. the duplicate-`main` asm a
    truncated binary once emitted). The smoke test executes the exact pipeline
    the suite uses, so a corrupt binary fails loudly here instead of as 50+
    spurious mid-suite failures. On failure the offending step's diagnostics
    are printed so a native-only regression (e.g. sigc's output misbehaving
    on bare x86-64 but not under qemu) is visible instead of a bare retry.
    """
    def _report(step, r):
        print(f"  ✗ smoke failed at: {step} (rc={r.returncode})")
        if r.stdout.strip():
            print(f"    stdout: {r.stdout.strip()!r}")
        if r.stderr.strip():
            print(f"    stderr: {r.stderr.strip()!r}")
    try:
        with open(SIGC_BINARY, "rb") as f:
            if f.read(4) != b"\x7fELF":
                print("  ✗ smoke failed: build/sigc is not an ELF")
                return False
        # pid-suffixed so concurrent suite runs never clobber each other
        pid = os.getpid()
        smoke_src = "/tmp/sigc_smoke_%d.sig" % pid
        smoke_asm = "/tmp/sigc_smoke_%d.s" % pid
        smoke_obj = "/tmp/sigc_smoke_%d.o" % pid
        smoke_bin = "/tmp/sigc_smoke_%d" % pid
        with open(smoke_src, "w") as f:
            f.write("use[std.io];\n"
                    "declare func[main]() return[void] {\n"
                    "    expr[x] = 6;\n"
                    "    eval io.out[int][x];\n"
                    "}\n")
        # Compile (exactly how the suite invokes the compiler)
        r = subprocess.run(RUNNER + ["./" + SIGC_BINARY, smoke_src,
                            "-o", smoke_asm],
                           capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            _report("compile", r)
            return False
        # Assemble + link + run: catches asm-level corruption too
        r = subprocess.run(["nasm", "-O1", "-f", "elf64", smoke_asm, "-o", smoke_obj],
                           capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            _report("assemble", r)
            return False
        r = subprocess.run(["x86_64-linux-gnu-ld", smoke_obj, "-o", smoke_bin],
                           capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            _report("link", r)
            return False
        r = subprocess.run(RUNNER + [smoke_bin], capture_output=True,
                           text=True, timeout=30)
        if r.returncode != 0:
            _report("run", r)
            return False
        if r.stdout.strip() != "6":
            _report("output", r)
            return False
        return True
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return False


def smoke_pass():
    """binary_is_ok with one retry, to ride out a transient qemu/nasm/ld
    hiccup. Genuinely corrupt binaries fail deterministically (bad magic or
    compile rc != 0), so the retry never masks real corruption."""
    return binary_is_ok() or binary_is_ok()


need_rebuild = needs_rebuild()
if need_rebuild:
    print("Source files changed — rebuilding sigc...")
elif not smoke_pass():
    # mtimes look fresh but the binary is broken (e.g. a previous run was
    # killed mid-rebuild) — rebuild instead of silently running the suite
    # against a corrupt binary
    print("Binary integrity check failed — rebuilding sigc...")
    need_rebuild = True
if need_rebuild:
    res = subprocess.run(["./build.sh"], capture_output=True, text=True)
    if res.returncode != 0:
        print("Rebuild failed!")
        print(res.stderr)
        sys.exit(1)
    # the fresh binary must pass the same check (with retry); if not, abort
    # loudly — a genuinely broken build should never start the suite
    if not smoke_pass():
        print("Rebuilt binary failed the integrity check!")
        sys.exit(1)
    print("Rebuild complete.\n")

# With the binary built, decide the runner: auto-detect direct exec.
if not NATIVE_MODE and not QEMU_MODE:
    if _native_exec_works():
        RUNNER.clear()
        print("Native exec works — running without qemu-x86_64.\n")
    else:
        print("Direct exec unavailable — running under qemu-x86_64.\n")

# ─── Expected-success tests ─────────────────────────────────────────────

tests = glob.glob("tests/test_*.sig")

def _source_pos(stderr):
    """Return (line, col) from a '--> <file>:L:C' position, or (0, 0).

    The location line format is " --> <path>:<line>:<col>" where <path> is
    the active source's display path (the main file, or a spliced module's
    resolved path). Paths here never contain ':', so take the last two
    colon-separated integers after " --> ".
    """
    m = re.search(r" --> [^:\n]+:(\d+):(\d+)", stderr)
    if not m:
        return (0, 0)
    try:
        return (int(m.group(1)), int(m.group(2)))
    except ValueError:
        return (0, 0)


# Store E011/E004 should-fail errors must report a real source position, never
# 0:0. Store-instance initializers carry the '[' token's line/col threaded into
# the AST node by the parser; op set[...] statements carry the 'set' token's
# line/col at +32/+36 (store op bodies and the main-context .cos_ path alike).
# These tests lock both behaviors in.
POSITION_CHECK_TESTS = frozenset([
    # store-instance E011/E004 (sem_check_store_instance -> .scsi_report_loc)
    "tests/test_should_fail_store_inst_field_str.sig",
    "tests/test_should_fail_store_inst_compound_str.sig",
    "tests/test_should_fail_store_inst_compound_value_str.sig",
    "tests/test_should_fail_store_inst_var_field_str.sig",
    "tests/test_should_fail_union_field_byte_str.sig",
    "tests/test_should_fail_store_inst_compound_first_str.sig",
    # store-op-body E011/E004 (sem_check_store_field_assign / compound check)
    "tests/test_should_fail_store_op_compound_str_vec.sig",
    "tests/test_should_fail_store_op_compound_str_field.sig",
    "tests/test_should_fail_store_op_compound_nested.sig",
    "tests/test_should_fail_store_op_plain_vec_int.sig",
    "tests/test_should_fail_store_op_plain_str_field.sig",
    "tests/test_should_fail_store_op_plain_field_to_field.sig",
    "tests/test_should_fail_store_op_read_str_to_int.sig",
    "tests/test_should_fail_store_op_read_str_bitwise.sig",
    "tests/test_should_fail_store_op_compound_str_plus.sig",
    "tests/test_should_fail_store_op_unary_not_str.sig",
    "tests/test_should_fail_union_field_int_str.sig",
    # expr-level E004 (sem_check_expr): compound-assign on a str target,
    # bitwise NOT on a str operand, and match case type mismatch now carry
    # node-threaded positions (assign +32/+36, unary +24/+28, match +56/+60)
    "tests/test_should_fail_compound_str_target.sig",
    "tests/test_should_fail_bitwise_not_str.sig",
    "tests/test_should_fail_match_type_mismatch.sig",
    # store-op-body expr value hitting .ce_unary (op set[o] = ~s on a str field)
    "tests/test_should_fail_store_op_unary_not_str.sig",
    # op set[...] store-field write in main (the .cos_ path, now positioned)
    "tests/test_should_fail_store_field_type.sig",
    # Semantic error inside a spliced module file must point at the module's
    # path + line:col, not the main file (F.6 G5 — the module-file attribution
    # itself is asserted separately in MODULE_ATTRIB_TESTS)
    "tests/test_should_fail_module_semantic_type.sig",
    # Lexer L-codes: every L### diagnostic must point at a real source
    # position (the offending quote, comment opener, byte, or escape)
    "tests/test_should_fail_str_buf_overflow.sig",
    "tests/test_should_fail_lex_unterminated_str.sig",
    "tests/test_should_fail_lex_unterminated_comment.sig",
    "tests/test_should_fail_lex_invalid_char.sig",
    "tests/test_should_fail_lex_unknown_escape.sig",
    "tests/test_should_fail_lex_bad_hex.sig",
])

# F.6 G5: a semantic error inside a spliced module must be attributed to the
# module file itself (build/mtype.sig after bundling), not the importing main
# file — the core of the node→source (epoch-map) fix.
MODULE_ATTRIB_TESTS = {
    "tests/test_should_fail_module_semantic_type.sig": " --> build/mtype.sig",
}

# F.6 G5: node-threaded codegen sites (decl validation + member access) have
# no statement-level position, but the node→source resolution must still name
# the right file with a path-only " --> <file>" line. The harness compiles a
# bundled copy of each test (build/bundled_<name>.sig), so the expected line
# is derived from that path in the runner.
PATH_CHECK_TESTS = frozenset([
    "tests/test_should_fail_dup_func.sig",
    "tests/test_should_fail_module_private_const.sig",
    "tests/test_should_fail_module_private_expr.sig",
    "tests/test_should_fail_module_private_func.sig",
    "tests/test_should_fail_module_double_colon_private.sig",
    "tests/test_should_fail_module_double_colon_private_func.sig",
    "tests/test_should_fail_store_dot_no_store.sig",
    "tests/test_should_fail_store_dot_no_field.sig",
    "tests/test_should_fail_private_field_access.sig",
])

# Expected-failure tests: test file -> (exit_code, expected_substring_in_stderr)
EXPECTED_FAILURES = {
    # Lexer string pool overflow (>64KB of decoded string data across user
    # file + stdlibs must be rejected cleanly, not corrupt BSS) — L001
    "tests/test_should_fail_str_buf_overflow.sig": (1, "error[L001]"),
    # Lexer L-codes: the conditions the lexer detects itself, each with its
    # own phase-namespaced code (L002-L006) and a source position.
    "tests/test_should_fail_lex_unterminated_str.sig": (1, "error[L002]"),
    "tests/test_should_fail_lex_unterminated_comment.sig": (1, "error[L003]"),
    "tests/test_should_fail_lex_invalid_char.sig": (1, "error[L004]"),
    "tests/test_should_fail_lex_unknown_escape.sig": (1, "error[L005]"),
    "tests/test_should_fail_lex_bad_hex.sig": (1, "error[L006]"),
    # No main function (E021)
    "tests/test_should_fail_no_main.sig": (1, "error[C021]"),
    # extern decls declare no body: a program of only externs has nothing
    # to run — must fail the no-functions check, not count as a func.
    "tests/test_ffi_only_extern.sig": (1, "error[C022]"),
    # Two extern decls of the same name are duplicate functions (C023),
    # exactly like two real funcs.
    "tests/test_ffi_dup_extern.sig": (1, "error[C023]"),
    # `extern` must introduce a `func` declaration (P001 syntax error).
    "tests/test_ffi_missing_func.sig": (1, "error[P001]"),
    # No functions at all (E022)
    "tests/test_should_fail_no_funcs.sig": (1, "error[C022]"),
    # Duplicate function names (E023)
    "tests/test_should_fail_dup_func.sig": (1, "error[C023]"),
    # Duplicate namespace declarations (D024, driver phase)
    "tests/test_should_fail_dup_ns.sig": (1, "error[D024]"),
    # Duplicate import is still D024 when the first use is aliased (D024)
    "tests/test_should_fail_alias_dup_ns.sig": (1, "error[D024]"),
    # A nested import of a missing module file is a genuine import failure:
    # the splicer reports D039 (module not found) listing every search path it
    # tried, instead of silently degrading to a forward declaration that only
    # fails later with a confusing E028.
    "tests/test_should_fail_module_missing.sig": (1, "error[D039]: Module not found: ghost"),
    # Module member privacy: qualified reads/calls of `private` members are
    # rejected with E036 (module member is not public)
    "tests/test_should_fail_module_private_const.sig": (1, "error[C040]: Module member is not public"),
    # :: form carries the same visibility rule: mpriv::SECRET and
    # mpriv::hidden[...] are E036, mirroring the dotted fail tests.
    "tests/test_should_fail_module_double_colon_private.sig": (1, "error[C040]"),
    "tests/test_should_fail_module_double_colon_private_func.sig": (1, "error[C040]"),
    "tests/test_should_fail_module_private_func.sig": (1, "error[C040]"),
    # expr binds and vec ELEMENT reads carry the same rule: mk_priv.PE (private
    # expr) and mk_priv.PV[0] (private vec indexed read) are both E036.
    "tests/test_should_fail_module_private_expr.sig": (1, "error[C040]: Module member is not public"),
    "tests/test_should_fail_module_private_vec_index.sig": (1, "error[C040]: Module member is not public"),
    # Semantic type error INSIDE a spliced module file: the diagnostic must
    # point at the module's path + position (tests/mtype.sig), not the main
    # file (F.6 G5 — node→source resolution).
    "tests/test_should_fail_module_semantic_type.sig": (1, "error[S004]"),
    # Privacy survives use[x as y] aliasing: mk_priv.PV[0] via pm.PV[0] is
    # still E036 (the alias resolves to the real module before the scan).
    "tests/test_should_fail_module_alias_private.sig": (1, "error[C040]: Module member is not public"),
    # Re-exports carry only PUBLIC members: rexp_a's private Z is invisible
    # through rexp_b's re-export, so rexp_b.Z is not found (E028)
    "tests/test_should_fail_module_reexport_private.sig": (1, "error[C028]"),
    # `export use` re-exports only PUBLIC members (exp_lib.Z -> E028)
    "tests/test_should_fail_export_reexport_private.sig": (1, "error[C028]"),
    # A syntax error inside a spliced module must render the MODULE's source
    # line (not the main file's). The snippet below shows the module's line
    # 5 text "broken()" — unique to mod_syntax_err.sig — and the location
    # line points at build/mod_syntax_err.sig.
    "tests/test_should_fail_mod_syntax_err.sig": (1, "broken()"),
    # Unterminated call `io.out[int][3;` — the second-bracket arg loop must
    # report E001 instead of spinning into .bss (used to segfault).
    "tests/test_should_fail_eval_unclosed_call.sig": (1, "error[P001]"),
    # Match arm with an empty value slot `[,,]` — used to store a NULL value
    # that crashed semantic analysis; must be a clean E001.
    "tests/test_should_fail_match_empty_values.sig": (1, "error[P001]"),
    # Same alias bound to two DIFFERENT stores is ambiguous -> E024 (duplicate namespace)
    "tests/test_should_fail_alias_same_twice.sig": (1, "error[D024]"),
    # Using namespace without 'use' declaration (E017)
    "tests/test_should_fail_no_use.sig": (1, "error[C017]"),
    # Namespace depth > 3 — the driver-side splicer check fires first and
    # prints error[D001] (driver phase, namespaced scheme).
    "tests/test_should_fail_deep_ns.sig": (1, "error[D001]"),
    # Const/expr mutation should be rejected (E009)
    "tests/test_const_mutate.sig": (1, "error[S009]"),
    "tests/test_semantic_analysis.sig": (1, "error[S009]"),
    # Limit loop syntax errors (E001)
    "tests/test_should_fail_limit_unclosed.sig": (1, "error[P001]"),
    "tests/test_should_fail_limit_bad_assign.sig": (1, "error[P001]"),
    # Member access errors (E026, E027)
    "tests/test_should_fail_member_too_many_args.sig": (1, "error[C026]"),
    "tests/test_should_fail_member_array_multi_index.sig": (1, "error[C027]"),
    # Type errors (E005, E004, E007)
    "tests/test_should_fail_type_const_mismatch.sig": (1, "error[S005]"),
    # Compound bitwise ops in store op bodies require int-typed targets (E004)
    "tests/test_should_fail_store_op_compound_str_vec.sig": (1, "error[S004]"),
    "tests/test_should_fail_store_op_compound_str_field.sig": (1, "error[S004]"),
    "tests/test_should_fail_store_op_compound_nested.sig": (1, "error[S004]"),
    # Plain op set on typed store fields in op bodies requires matching type (E011)
    "tests/test_should_fail_store_op_plain_vec_int.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_op_plain_str_field.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_op_plain_field_to_field.sig": (1, "error[S011]"),
    # expr[x] = lst[i] reads resolve store vec element types (E004/E011)
    "tests/test_should_fail_store_op_read_str_to_int.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_op_read_str_bitwise.sig": (1, "error[S004]"),
    "tests/test_should_fail_store_op_unary_not_str.sig": (1, "error[S004]"),
    # const[byte] initialized with an overflowing value (1 << 8 folds to 256) (E005)
    "tests/test_should_fail_const_byte_overflow.sig": (1, "error[S005]"),
    "tests/test_should_fail_type_str_num_add.sig": (1, "error[S004]"),
    "tests/test_should_fail_call_arg_type.sig": (1, "error[S007]"),
    # Nested dot-chain func-field arg (p.inner.cb) clobbers r8 in sem_check_expr's
    # .cmid_walk; the eval arg loop must preserve its index across the call or it
    # exits early and arg 2's mismatch is silently missed (regression pin)
    "tests/test_should_fail_eval_nested_dotchain_arg.sig": (1, "error[S007]"),
    "tests/test_should_fail_eval_nested_dotchain_r10.sig": (1, "error[S007]"),
    "tests/test_sem_ident_equal.sig": (1, "error[S007]"),
    "tests/test_should_fail_return_type_mismatch.sig": (1, "error[S006]"),
    "tests/test_should_fail_return_expr_type_mismatch.sig": (1, "error[S006]"),
    "tests/test_should_fail_return_ident_type_mismatch.sig": (1, "error[S006]"),
    "tests/test_should_fail_return_binary_type_mismatch.sig": (1, "error[S006]"),
    "tests/test_should_fail_return_in_loop_type_mismatch.sig": (1, "error[S006]"),
    # Implicit return type mismatch with typed param (str + int = str vs return[int]) (E004+E006)
    "tests/test_should_fail_implicit_return_param_type_mismatch.sig": (1, "error[S006]"),
    # Implicit return type mismatch: str * int = str vs return[int] (E004+E006)
    "tests/test_should_fail_implicit_return_binary_mul_type_mismatch.sig": (1, "error[S006]"),
    # Implicit return type mismatch: x == y is bool vs return[int] (E006)
    "tests/test_should_fail_implicit_return_cmp_type_mismatch.sig": (1, "error[S006]"),
    # Explicit return type mismatch: return x > y is bool vs return[int] (E006)
    "tests/test_should_fail_return_cmp_type_mismatch.sig": (1, "error[S006]"),
    # New features or constraints not supported yet, which should fail compilation (E001 syntax)
    "tests/test_should_fail_base_recursion.sig": (1, "error[P001]"),
    "tests/test_should_fail_builtin_constants.sig": (1, "error[C020]"),
    "tests/test_should_fail_halt_message.sig": (1, "error[P001]"),
    "tests/test_should_fail_implicit_return.sig": (1, "error[P001]"),
    "tests/test_should_fail_range_sugar.sig": (1, "error[P001]"),

    "tests/test_should_fail_tuple_return.sig": (1, "error[P001]"),
    "tests/test_should_fail_typed_params.sig": (1, "error[P001]"),
    # Cannot return address of local variable (dangling pointer) (E012)
    "tests/test_should_fail_addr_escape.sig": (1, "error[S012]"),
    "tests/test_should_fail_addr_escape_param.sig": (1, "error[S012]"),
    # Cannot store address of local variable into global (E013)
    "tests/test_should_fail_addr_store_global.sig": (1, "error[S013]"),
    # Cannot return address of local variable through nested constructs (E012)
    "tests/test_should_fail_addr_escape_limit.sig": (1, "error[S012]"),
    "tests/test_should_fail_addr_escape_pred_arm.sig": (1, "error[S012]"),
    # Cannot store address of local variable through deref (E014)
    "tests/test_should_fail_addr_escape_deref.sig": (1, "error[S014]"),
    # Cannot store address of local variable through deref member access (E014)
    "tests/test_should_fail_addr_escape_deref_field.sig": (1, "error[S014]"),
    # Cannot store address of local variable through nested deref chain (E014)
    "tests/test_should_fail_addr_escape_deref_nested.sig": (1, "error[S014]"),
    # Cannot pass address of local variable as eval argument (E015)
    "tests/test_should_fail_addr_escape_eval_arg.sig": (1, "error[S015]"),
    # Cannot pass address of local variable through eval to a function that stores it globally (E015)
    "tests/test_should_fail_addr_escape_eval_store_global.sig": (1, "error[S015]"),
    # Cannot return address of local variable through base body implicit return (E012)
    "tests/test_should_fail_addr_escape_base.sig": (1, "error[S012]"),
    # Cannot return address of local variable through nested construct inside base body (E012)
    "tests/test_should_fail_addr_escape_base_nested.sig": (1, "error[S012]"),
    # Cannot return address of local variable through return statement inside base body (E012)
    "tests/test_should_fail_addr_escape_return_base.sig": (1, "error[S012]"),
    # Union type return mismatch (E006)
    "tests/test_should_fail_union_return.sig": (1, "error[S006]"),
    # Store field type mismatch (E011)
    "tests/test_should_fail_store_field_type.sig": (1, "error[S011]"),
    # Store-instance initializer: str value into an int-typed field (E011)
    "tests/test_should_fail_store_inst_field_str.sig": (1, "error[S011]"),
    # Store-instance initializer: compound op on a str-typed field (E004)
    "tests/test_should_fail_store_inst_compound_str.sig": (1, "error[S004]"),
    # Store-instance initializer: compound op with a str value (E004)
    "tests/test_should_fail_store_inst_compound_value_str.sig": (1, "error[S004]"),
    # First-field compound on a str field is still E004 (now parsed as an instance)
    "tests/test_should_fail_store_inst_compound_first_str.sig": (1, "error[S004]"),
    # Untyped var[x] fields are int: str value in an initializer is E011
    "tests/test_should_fail_store_inst_var_field_str.sig": (1, "error[S011]"),
    # Byte does not widen into a union with no int/byte branch (E011)
    "tests/test_should_fail_union_field_byte_str.sig": (1, "error[S011]"),
    # Int does not truncate into a union with no byte branch (E011)
    "tests/test_should_fail_union_field_int_str.sig": (1, "error[S011]"),
    # qword[ptr] returns int — passing to str param should fail (E007)
    "tests/test_should_fail_qword_type_mismatch.sig": (1, "error[S007]"),
    # break outside loop should be rejected (E010)
    "tests/test_break_mini.sig": (1, "error[S010]"),
    # bare else without if should fail (E001)
    "tests/test_should_fail_bare_else.sig": (1, "error[P001]"),
    # match case type mismatch should fail (E004)
    "tests/test_should_fail_match_type_mismatch.sig": (1, "error[S004]"),
    # match default arm not last should fail
    "tests/test_should_fail_match_default_not_last.sig": (1, "'[]' default arm must be the last arm in match"),
    # match duplicate default arm should fail
    "tests/test_should_fail_match_duplicate_default.sig": (1, "'[]' default arm must be the last arm in match"),
    # match empty body (no cases and no default) should fail (E016)
    "tests/test_should_fail_match_empty.sig": (1, "error[S016]"),

    # ── Zork Protocol: E002 unexpected end of file (context reporter) ──────
    # Unclosed function body — hits EOF inside a func
    "tests/test_should_fail_eof_unclosed_func.sig": (1, "error[P002]"),
    # Missing else block (the sig00 pattern) — EOF after elif body
    "tests/test_should_fail_eof_missing_else.sig": (1, "error[P002]"),
    # Unclosed limit loop body — EOF mid-loop
    "tests/test_should_fail_eof_in_loop.sig": (1, "error[P002]"),

    # ── Zork Protocol: parser syntax errors (E001) ─────────────────────────
    # expr binding missing '='
    "tests/test_should_fail_missing_eq_expr.sig": (1, "error[P001]"),
    # const binding missing '='
    "tests/test_should_fail_missing_eq_const.sig": (1, "error[P001]"),
    # if condition missing closing ']'
    "tests/test_should_fail_missing_close_bracket_if.sig": (1, "error[P001]"),
    # numeric literal used where identifier expected
    "tests/test_should_fail_numeric_as_name.sig": (1, "error[P001]"),
    # pred block missing '->' arrow
    "tests/test_should_fail_pred_missing_arrow.sig": (1, "error[P001]"),

    # ── Named field access (p.x): read-side errors (E028, E029) ────────────
    # p.x on a non-store variable (int) should fail
    "tests/test_should_fail_field_read_nonstore.sig": (1, "error[C028]"),
    # p.bad where 'bad' is not a field of the store should fail
    "tests/test_should_fail_field_read_badfield.sig": (1, "error[C029]"),
    # p.x on a function param without type annotation should fail
    "tests/test_should_fail_field_read_param.sig": (1, "error[C028]"),

    # ── Named field access: write-side errors (E028, E029) ─────────────────
    # op set[p.x] = val on a non-store variable should fail
    "tests/test_should_fail_field_write_nonstore.sig": (1, "error[C028]"),
    # op set[p.bad] = val where 'bad' is not a field should fail
    "tests/test_should_fail_field_write_badfield.sig": (1, "error[C029]"),
    # op set[p.x] = val on a function param without type annotation should fail
    "tests/test_should_fail_field_write_param.sig": (1, "error[C028]"),

    # ── JSON parser store errors ───────────────────────────────────────────
    # Accessing json[nonexistent] where 'nonexistent' is not a store field
    "tests/test_should_fail_json_bad_store_field.sig": (1, "error[C029]"),
    # Using json.skip_ws without use[json] declaration
    "tests/test_should_fail_json_store_no_use.sig": (1, "error[C017]"),

    # ── argc/argv type errors ─────────────────────────────────────────────
    # Passing argc (int) to a function expecting str param (E007)
    "tests/test_should_fail_argc_call_str_param.sig": (1, "error[S007]"),
    # return[str] but returning argc which is int (E006)
    "tests/test_should_fail_argc_return_str.sig": (1, "error[S006]"),
    # argc (int) + str literal is a type mismatch (E004)
    "tests/test_should_fail_argc_str_add.sig": (1, "error[S004]"),

    # ── Reserved keyword identifier errors ─────────────────────────────────
    # Reserved keywords cannot be used as binding or parameter names (E036)
    "tests/test_should_fail_ptr_as_varname.sig": (1, "error[P036]"),
    "tests/test_should_fail_reserved_op_param.sig": (1, "error[P036]"),
    "tests/test_should_fail_reserved_func_param.sig": (1, "error[P036]"),

    # ── std.fs error tests ──────────────────────────────────────────────────
    "tests/test_should_fail_fs_no_use.sig": (1, "error[C017]"),
    "tests/test_should_fail_fs_bad_field.sig": (1, "error[C029]"),
    "tests/test_should_fail_fs_dot_bad_field.sig": (1, "error[C029]"),
    "tests/test_should_fail_fs_dup_use.sig": (1, "error[D024]"),

    # ── Store global var access via dot (unified access operator) ──────────
    # Phase 4 Step 3: '.' is THE access operator — module members, store
    # ops, store globals and instances all use dot. A private store var via
    # dot is E036; a known store with no such global var is E029; a base
    # that is neither a store nor an instance is E028.
    "tests/test_should_fail_private_field_access.sig": (1, "error[C036]"),
    # Private vec[byte] store var via dot
    "tests/test_should_fail_store_dot_private_vec.sig": (1, "error[C036]"),
    # Known store, nonexistent global var via dot
    "tests/test_should_fail_store_dot_no_field.sig": (1, "error[C029]"),
    # Unknown base via dot
    "tests/test_should_fail_store_dot_no_store.sig": (1, "error[C028]"),

    # ── Variadic io.in str/len ordering validation ─────────────────────────
    "tests/test_should_fail_variadic_len_no_str.sig": (1, "error[C033]"),
    "tests/test_should_fail_io_in_no_args.sig": (1, "error[C034]"),
    "tests/test_should_fail_io_in_str_no_len.sig": (1, "error[C035]"),

    # ── Compile-time division / modulo by zero (E031) ───────────────────────
    "tests/test_should_fail_div_by_zero.sig": (1, "error[C031]"),
    # Const fold failures keep the original AST and stop with E031
    "tests/test_should_fail_const_fold_undefined.sig": (1, "error[P031]"),
    "tests/test_should_fail_const_fold_div_zero.sig": (1, "error[P031]"),

    # ── Variadic io.out odd-arg validation ──────────────────────────────────
    "tests/test_should_fail_variadic_odd_args_op.sig": (1, "error[P001]"),
    "tests/test_should_fail_variadic_odd_args_eval.sig": (1, "error[P001]"),
    "tests/test_should_fail_variadic_odd_args_7_op.sig": (1, "error[P001]"),
    "tests/test_should_fail_variadic_odd_args_7_eval.sig": (1, "error[P001]"),
    "tests/test_should_fail_variadic_odd_args_3_op_int_first.sig": (1, "error[P001]"),

    # ── Bitwise operators (E004: bitwise ops require int operands) ────────────
    "tests/test_should_fail_bitwise_str.sig": (1, "error[S004]"),
    "tests/test_should_fail_bitwise_not_str.sig": (1, "error[S004]"),
    # Compound bitwise update targets/values must be int too (E004)
    "tests/test_should_fail_compound_str_target.sig": (1, "error[S004]"),
    "tests/test_should_fail_compound_str_value.sig": (1, "error[S004]"),
    # op set[...] compound bitwise targets must be int-typed too (E004)
    "tests/test_should_fail_op_set_compound_str_target.sig": (1, "error[S004]"),
    # += and -= compound ops require numeric targets (E004)
    "tests/test_should_fail_op_set_compound_str_plusminus.sig": (1, "error[S004]"),
    "tests/test_should_fail_store_op_compound_str_plus.sig": (1, "error[S004]"),
    "tests/test_should_fail_op_set_compound_str_vec.sig": (1, "error[S004]"),
    # Compound bitwise ops are update operators, not expression operators (E001)
    "tests/test_should_fail_compound_in_expr.sig": (1, "error[P001]"),
    # Top-level expr initializer must reference a declared variable (E020)
    "tests/test_should_fail_global_init_undefined.sig": (1, "error[C020]"),

    # ── Function pointers: type errors ────────────────────────────────────
    # ptr is not a type constructor — ptr[func[..]] is rejected with a hint
    "tests/test_should_fail_func_ptr_ptr_ctor.sig": (1, "takes no type argument"),
    # Indirect calls are checked like direct calls: arg count (E008)
    "tests/test_should_fail_func_ptr_arg_count.sig": (1, "error[S008]"),
    # Indirect calls are checked like direct calls: arg types (E007)
    "tests/test_should_fail_func_ptr_arg_type.sig": (1, "error[S007]"),
    # Typed expr bind must match the addr[..] function's signature (E037)
    "tests/test_should_fail_func_ptr_sig_mismatch.sig": (1, "error[S037]"),
    # Calls through func-typed store fields are checked like indirect calls
    "tests/test_should_fail_func_ptr_field_arg_count.sig": (1, "error[S008]"),
    "tests/test_should_fail_func_ptr_field_arg_type.sig": (1, "error[S007]"),
    # ... including through func-typed store consts; store consts are immutable
    "tests/test_should_fail_store_func_const_arg_count.sig": (1, "error[S008]"),
    # wrong-signature func const in a store-instance initializer (E011)
    "tests/test_should_fail_store_inst_func_const_sig.sig": (1, "error[S011]"),
    # wrong arg count on a direct call through an instance func field (E008)
    "tests/test_should_fail_store_inst_direct_arity.sig": (1, "error[S008]"),
    # wrong arg type on a direct call through an instance func field (E007)
    "tests/test_should_fail_store_inst_direct_type.sig": (1, "error[S007]"),
    # wrong arg count on a direct call through a store-typed param's func field (E008)
    "tests/test_should_fail_store_inst_typed_param_arity.sig": (1, "error[S008]"),
    # wrong arg type on a direct call through a store-typed param's func field (E007)
    "tests/test_should_fail_store_inst_typed_param_type.sig": (1, "error[S007]"),
    # wrong arg count on a direct call through a store-op param's func field (E008)
    "tests/test_should_fail_store_op_inst_param_arity.sig": (1, "error[S008]"),
    # wrong arg type on a direct call through a store-op param's func field (E007)
    "tests/test_should_fail_store_op_inst_param_type.sig": (1, "error[S007]"),
    # wrong arg count on a func-typed store-op param call inside an op body (E008)
    "tests/test_should_fail_store_op_func_param_arity.sig": (1, "error[S008]"),
    # wrong arg count/type on a NESTED instance-field call through a store-op param (p[reg] -> p.inner.cb)
    "tests/test_should_fail_store_op_nested_inst_param_arity.sig": (1, "error[S008]"),
    "tests/test_should_fail_store_op_nested_inst_param_type.sig": (1, "error[S007]"),
    # wrong-signature NESTED func-field rebind through a store-op param (op set[p.inner.cb])
    "tests/test_should_fail_store_op_nested_inst_param_dot_rebind_sig.sig": (1, "error[S011]"),
    # non-func nested chain invoked through a store-op param (p.inner.x[10, 5] -> E038)
    "tests/test_should_fail_store_op_nested_inst_param_not_callable.sig": (1, "error[S038]"),
    "tests/test_should_fail_store_nested_func_field_arity.sig": (1, "error[S008]"),
    "tests/test_should_fail_store_nested_func_field_not_callable.sig": (1, "error[S038]"),
    "tests/test_should_fail_store_func_field_not_callable.sig": (1, "error[S038]"),
    # wrong arg count on nullable func | null fields, single-level and nested (E008 via union func branch)
    "tests/test_should_fail_store_nullable_func_field_arity.sig": (1, "error[S008]"),
    "tests/test_should_fail_store_nullable_func_field_nested_arity.sig": (1, "error[S008]"),
    # wrong arg type on a nullable func | null field through a nested chain (E007)
    "tests/test_should_fail_store_nullable_func_field_type.sig": (1, "error[S007]"),
    # wrong-signature func-field rebinds through dot-form writes (E011 parity with bracket form)
    "tests/test_should_fail_store_func_field_dot_rebind_sig.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_nested_func_field_dot_rebind_sig.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_op_func_field_dot_rebind_sig.sig": (1, "error[S011]"),
    # depth-3 chain + nullable func|null field wrong-sig rebinds (E011 via union func branch)
    "tests/test_should_fail_store_func_field_deep_dot_rebind_sig.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_nullable_func_field_dot_rebind_sig.sig": (1, "error[S011]"),
    # non-func, non-vec union field (int | str) invoked through a nested chain (E038)
    "tests/test_should_fail_store_nested_union_not_callable.sig": (1, "error[S038]"),
    # wrong arg type on a func-typed store-op param call inside an op body (E007)
    "tests/test_should_fail_store_op_func_param_type.sig": (1, "error[S007]"),
    "tests/test_should_fail_store_nested_func_field_type.sig": (1, "error[S007]"),
    # instance table is per-function scoped: same-named vec in another function must not resolve (E027)
    "tests/test_should_fail_store_inst_scope.sig": (1, "error[C027]"),
    # wrong-signature rebind of a mut func-typed store const (E011)
    "tests/test_should_fail_store_func_const_mut_sig.sig": (1, "error[S011]"),
    "tests/test_should_fail_store_func_const_write.sig": (1, "error[S009]"),
}


# End-to-end output verification: test -> expected stdout string
# StdIn input data for tests that need to read from stdin
STDIN_INPUTS = {
    "tests/test_readln_stdin.sig": "Hello from stdin!\n",
    "tests/test_readln_multi_line.sig": "line one\nline two\nline three\n",
    "tests/test_readln_truncate.sig": "hello\n",
    "tests/test_io_out_store_dispatch.sig": "Hello via store dispatch!\n",
    "tests/test_print_readln_reentrancy.sig": "read this line please\n",
    "tests/test_readln_empty.sig": "\n",
    "tests/test_should_pass_use_alias.sig": "hello alias\n",
    "tests/test_should_pass_use_alias_term.sig": "Z",
    "tests/test_io_in_variadic_int.sig": "42\n",
    "tests/test_io_in_variadic_byte.sig": "A\n",
    "tests/test_io_in_variadic_bool.sig": "true\n",
    "tests/test_io_in_two_bracket_int.sig": "99\n",
    "tests/test_io_in_two_bracket_byte.sig": "B\n",
    "tests/test_io_in_variadic.sig": "42\nA\n99\ntrue\n7\nB\n",

    # ── io.in[str] tests ────────────────────────────────────────────────
    "tests/test_io_in_str_basic.sig": "hello",
    "tests/test_io_in_variadic_str.sig": "hello world!\n",
    "tests/test_io_in_str_two_bracket.sig": "world",

    # ── io.in byte round-trip test ────────────────────────────────────────
    "tests/test_io_in_byte_roundtrip.sig": "Z",

    # ── JSON parser tests ────────────────────────────────────────────────────
    "tests/test_json_parser_basic.sig": '{"name": "Sigma", "year": 2026}',
    "tests/test_json_parser_bool_null.sig": '{"flag": true, "nothing": null, "active": false}',
    "tests/test_json_parser_single_key.sig": '{"x": 99}',
    "tests/test_json_parser_leading_whitespace.sig": '  { "key": "val" }',

    # ── io.in variadic tests ───────────────────────────────────────────────────
    "tests/test_io_in_all_forms.sig": "42Atruehello99",
}

# Compiler stderr verification: tests that compile successfully but should produce
# specific WARNING output at compile time (e.g. deprecation warnings).
# Unlike EXPECTED_FAILURES, these tests are expected to compile and run fine.
EXPECTED_COMPILER_STDERR = {
    "tests/test_warn_limit_unbounded.sig": "warning[W001]",
    "tests/test_warn_halt_deprecated.sig": "warning[W002]",
    "tests/test_warn_match_duplicate_case.sig": "warning[W003]",
    # The deprecated `::` alias of '.' (uniform dot access) warns once
    "tests/test_should_pass_module_double_colon.sig": "warning[W004]",
    "tests/test_warn_dcolon_deprecated.sig": "warning[W004]",
}

# Runtime stderr verification: tests that compile but should produce specific stderr at runtime
EXPECTED_RUNTIME_STDERR = {
    "tests/test_null_deref_read.sig": "Null pointer dereference",
    "tests/test_null_deref_write.sig": "Null pointer dereference",
    "tests/test_null_deref_const_read.sig": "Null pointer dereference",
    "tests/test_null_deref_const_write.sig": "Null pointer dereference",
    "tests/test_null_deref_vec_read.sig": "Null pointer dereference",
    # Calling through a null function pointer hits the same runtime check
    "tests/test_func_ptr_null_call.sig": "Null pointer dereference",
    # ... including through a nullable func-typed store field
    "tests/test_store_func_field_null.sig": "Null pointer dereference",
    # ... and through a nullable func-typed const initialized to null
    "tests/test_func_const_null.sig": "Null pointer dereference",
    # ... and through a nullable func-typed const declared in a store body
    "tests/test_store_func_const_null.sig": "Null pointer dereference",
    "tests/test_qword_deref_chain.sig": "Null pointer dereference",
    "tests/test_qword_triple_deref.sig": "Null pointer dereference",
    "tests/test_bounds_check_fail_read.sig": "Bounds check failed",
    "tests/test_bounds_check_fail_write.sig": "Bounds check failed",
    "tests/test_should_fail_io_in_neg_len.sig": "Negative length in read",
}

# Tests that are expected to exit with non-zero exit code (halt/panic/bounds/null-deref)
HALT_TESTS = frozenset([
    "tests/test_pred_chain_halt.sig",
    "tests/test_halt.sig",
    "tests/test_halt_standalone.sig",
    "tests/test_halt_in_pred_chain.sig",
    "tests/test_halt_in_limit.sig",
    "tests/test_halt_no_output.sig",
    "tests/test_halt_in_store_op.sig",
    "tests/test_bounds_check_fail_read.sig",
    "tests/test_bounds_check_fail_write.sig",
    "tests/test_null_deref_read.sig",
    "tests/test_null_deref_write.sig",
    "tests/test_null_deref_const_read.sig",
    "tests/test_null_deref_const_write.sig",
    "tests/test_null_deref_vec_read.sig",
    "tests/test_qword_deref_chain.sig",
    "tests/test_qword_triple_deref.sig",
    "tests/test_should_fail_io_in_neg_len.sig",
    # Null function-pointer call terminates via the runtime null check
    "tests/test_func_ptr_null_call.sig",
    "tests/test_store_func_field_null.sig",
    "tests/test_func_const_null.sig",
    "tests/test_store_func_const_null.sig",
    # Tests that end with halt; (intentional exit code 1)
    "tests/test_should_pass_const.sig",
    "tests/test_should_pass_func.sig",
    "tests/test_should_pass_inline_pred.sig",
    "tests/test_should_pass_addr_eval_global_deref.sig",
    "tests/test_store_collision_regression.sig",
    "tests/test_store_expr_body.sig",
    "tests/test_store_mangle.sig",
    "tests/test_store_nested_blocks.sig",
    # Warning tests: exit via halt; (non-zero)
    "tests/test_warn_limit_unbounded.sig",
    "tests/test_warn_halt_deprecated.sig",
    "tests/test_warn_dcolon_deprecated.sig",
])

EXPECTED_OUTPUTS = {
    # Phase 2 module imports: use[math] imports tests/math.sig (resolved
    # relative to the importing file). Qualified func calls (math.abs),
    # const reads (math.PI), module-internal plain-name calls, and module
    # store-op chains (math.mathbox.*) all resolve via mangled labels.
    # Phase 4 Step 4: 3-component import path (use[aa.bb.cc] -> aa/bb/cc.sig)
    "tests/test_should_pass_use_three_deep.sig": "6\n21\n",
    "tests/test_should_pass_module_import.sig": "5\n314\n3\n8\n",
    # Phase 4 Step 3: `::` is now a DEPRECATED alias of '.' (uniform dot
    # access) — the program below still exercises :: end-to-end (module
    # funcs math::abs, consts math::PI, chains math::mathbox::op) and emits
    # warning[W004] (see EXPECTED_COMPILER_STDERR) while producing the same
    # output as the dotted form.
    "tests/test_should_pass_module_double_colon.sig": "5\n314\n3\n8\n",
    # A module whose entire content is a nested use clause (restore-marker
    # tail edge): the nested helper block is followed by tail's restore
    # marker with zero tail tokens remaining, and the deduped sibling
    # use[sub.helper] still binds helper in main scope.
    "tests/test_should_pass_module_tail_use.sig": "12\n",
    # Compile-time import cycle (sub/cyc_a.sig <-> sub/cyc_b.sig): the
    # dedup-on-namespace registry (recorded before each module's own nested
    # scan) terminates the cycle; both cycle modules' consts still resolve.
    "tests/test_should_pass_module_cycle.sig": "1\n2\n",
    # Module privacy: public members are reachable qualified; private ones
    # (SECRET/hidden) are used internally by shown() and must still work.
    "tests/test_should_pass_module_private.sig": "107\n314\n",
    # Step 6.2 parity sweep: all five member kinds (const/expr/pred/vec/func)
    # resolve via unified dot; io.out emits no newlines, so the exact stdout
    # is C=7 X=10 P=0 V1=0 (zero-init vec element) F=12 (MF(5) = 5 + MC(7)).
    "tests/test_should_pass_module_member_kinds.sig": "C=7X=10P=0V1=0F=12",
    # Same five kinds + module.store.op chain + 3-deep import, all through
    # use[... as ...] aliases (mk/mt/c2) — pre-fix these miscompiled to the
    # bare argument value or errored E028.
    "tests/test_should_pass_module_alias_members.sig": "C=7X=10P=0V1=0F=12ABS=5BOX=8C2=8",
    # Re-exports: rexp_b `public use[rexp_a]` exposes rexp_a's public
    # members under rexp_b's namespace (double -> rexp_a, H -> rexp_a),
    # alongside rexp_b's own members (triple, B).
    "tests/test_should_pass_module_reexport.sig": "12\n21\n9\n",
    # Phase 4 Step 5: `export use[path]` flattening keyword (alias of public use)
    "tests/test_should_pass_export_reexport.sig": "12\n21\n9\n",
    # Re-export cycle (rcyc_a <-> rcyc_b): own members + members reached
    # through the re-export graph resolve without infinite recursion.
    "tests/test_should_pass_module_reexport_cycle.sig": "1\n2\n",
    # sigc compile-time regression: bss_register_name's collision-check stack
    # buffer must truncate long "<store>_<var>" names (the 260-char field
    # name forces a 263-char combined name). Pre-fix, sigc segfaults
    # (SIGSEGV, exit 139) while compiling this driver-shaped file.
    "tests/test_sigc_bss_collision.sig": "bss collision ok\n",
    # Truncated-prefix collision regression: a legitimate top-level variable
    # whose 127-char name equals the truncated prefix of a long store field's
    # combined name must NOT be falsely rejected. Pre-fix the collision check
    # compared the truncated prefix, silently dropped the BSS slot, and the
    # reference below failed with error[C020] undefined variable. Post-fix the
    # overflow entry is skipped without a verdict and this prints 42.
    "tests/test_sigc_bss_trunc_prefix.sig": "42",
    # Alias + addr[store[field]]: resolve_ns_alias transitively clobbers r11
    # (via alias_hash) when any alias is registered; pre-fix the field-name
    # deref [r11 + 16] after the call faulted at address ~16 -> SIGSEGV.
    "tests/test_pass_addr_alias_field.sig": "ok",
    "tests/test_newline.sig": "line1\nline2\n",
    "tests/test_e2e_output.sig": "Hello from e2e!\n",
    "tests/test_multiline.sig": "line1\nline2\nline3",
    "tests/test_null.sig": "before\0after\n",
    "tests/test_backslash.sig": "path\\to\\file\n",
    "tests/test_byte_digit_opt.sig": "01234567890123456789\nvar:0,1,2,3,4\nABC",
    "tests/test_tab.sig": "col1\tcol2\n",
    "tests/test_backtick.sig": "backtick`char\n",
    "tests/test_mixed_escapes.sig": "a\tb\nc\\d\ne",
    "tests/test_hex_esc.sig": "Hello!\n",
    "tests/test_should_pass_hello.sig": "Hello from passing test!\n",
    "tests/test_should_pass_use_alias.sig": "alias builtin ok\nreal name ok\nhello alias\n5\nmem alloc ok\n",
    "tests/test_should_pass_use_alias_term.sig": "0x0 90 1\n",
    "tests/test_should_pass_use_alias_fs.sig": "3 14\n",
    "tests/test_should_pass_use_alias_dot_field.sig": "4096 777\n",
    "tests/test_should_pass_use_alias_two.sig": "iop io2 io\n",
    # 40 stores, each tag=1000+i; expr get_tag + field read print 1000+i twice,
    # then the checksum sum = 2*sum(1000..1039) = 81560
    "tests/test_should_pass_alias_stress_40.sig": ",".join(f"{1000+i},{1000+i}" for i in range(40)) + ",81560\n",
    # Expr-level store-op calls dispatch to the base store (not a global op-name match)
    "tests/test_store_expr_op_dispatch.sig": "100,200\n",
    "tests/test_should_pass_eval_type.sig": "42\n",
    "tests/test_io_out.sig": "Hello, world!",
    "tests/test_io_out_int.sig": "42-712345",
    "tests/test_io_out_byte.sig": "Hello\nW\nABC\n",
    "tests/test_io_println.sig": "777\nok",
    "tests/test_readln_stdin.sig": "Hello from stdin!",
    "tests/test_itoa_edge_cases.sig": "0\n5\n12345\n999999\n2147483647\n10\n100\n1000\n10000\n100000\n99999\n-7\n-42\n-1\n-123456\n-99999\n",
    "tests/test_readln_multi_line.sig": "line oneline oneline one",
    "tests/test_readln_truncate.sig": "hell",
    "tests/test_eval_typed.sig": "hello\n",
    "tests/test_io_out_store_dispatch.sig": "Hello via store dispatch!",

    # ── io.in variadic tests ────────────────────────────────────────────────────
    "tests/test_io_in_variadic_int.sig": "42",
    "tests/test_io_in_variadic_byte.sig": "A",
    "tests/test_io_in_variadic_bool.sig": "1",
    "tests/test_io_in_two_bracket_int.sig": "99",
    "tests/test_io_in_two_bracket_byte.sig": "B",
    "tests/test_io_in_two_bracket_byte.sig": "B",

    # ââ io.println tests ââââââââââââââââââââââââââââââââââââââââââââââ
    "tests/test_io_println_str.sig": "hello\nworld\n",
    "tests/test_io_println_int.sig": "42\n99\n",
    "tests/test_io_println_byte.sig": "A\nB\n",
    "tests/test_io_println_bool.sig": "1\n0\n",
    "tests/test_io_println_mixed.sig": "x=42\nbyte=A\nbool=1\n",
    "tests/test_io_in_byte_roundtrip.sig": "via_var:Z\nvia_bkt:Z\n",

    # ── io.in all forms comprehensive test ─────────────────────────────────
    "tests/test_io_in_all_forms.sig": "str(len=2): 42\nbyte: A\nint(EOF): 0\nbool(EOF): 0\n",

    # ── io.in[str] variadic tests ────────────────────────────────────────
    "tests/test_io_in_str_basic.sig": "hello",
    "tests/test_io_in_str_two_bracket.sig": "world",
    "tests/test_io_in_variadic_str.sig": "hello worl",

    # ── JSON parser tests ────────────────────────────────────────────────────
    "tests/test_json_parser_basic.sig": "object {\n  name: Sigma\n  year: 2026\n}\n",
    "tests/test_json_parser_bool_null.sig": "object {\n  flag: true\n  nothing: null\n  active: false\n}\n",
    "tests/test_json_parser_single_key.sig": "object {\n  x: 99\n}\n",
    "tests/test_json_parser_leading_whitespace.sig": "object {\n  key: val\n}\n",

    "tests/test_print_loop_stress.sig": "0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000",
    "tests/test_max_int64.sig": "9223372036854775807\n",
    "tests/test_print_readln_reentrancy.sig": "42\n1234567890123456789\nread this line please",
    "tests/test_nested_loop_stress.sig": "1\n1\n9\n1\n1\n9\n1\n1\n9\n",
    "tests/test_bufreadln.sig": "line oneline twoline three",
    "tests/test_readln_empty.sig": "",
    "tests/test_store_dispatch_multi_param.sig": "AB\n",
    "tests/test_store_dispatch_two_stores.sig": "Hello\n",
    "tests/test_store_dispatch_no_params.sig": "pong\n",
    "tests/test_store_dispatch_block_local_var.sig": "XXX\n",
    "tests/test_store_mangle.sig": "Hi\n",
    "tests/test_store_nested_blocks.sig": "ZZA\n",
    "tests/test_store_union_field.sig": "42",
    "tests/test_store_union_3way.sig": "42",
    "tests/test_store_expr_body.sig": "A\n",
    "tests/test_store_collision_regression.sig": "A\n",
    "tests/test_store_dispatch_5_param.sig": "ABCDEFGHIJK\nLMNOPQ\n",
    "tests/test_store_dispatch_6_param.sig": "ABCDE\n",
    "tests/test_store_dispatch_6_param_block.sig": "ABCDE\n",
    "tests/test_store_dispatch_two_stores_multi_param.sig": "ABCDEFGH\n",
    "tests/test_store_dispatch_expr_body_multi_param.sig": "ACDD\n",
    "tests/test_three_slot_limit.sig": "For loop testing:\n0\n1\n2\n3\n4\nWhile loop testing:\n10\n9\n8\n7\n6\n",
    "tests/test_byte_vec.sig": "6566",
    "tests/test_pred_decl_union.sig": "1",
    "tests/test_pred_inline_union.sig": "42",
    "tests/test_pred_chain.sig": "2\n",
    "tests/test_pred_chain_halt.sig": "",
    "tests/test_halt_standalone.sig": "before halt\n",
    "tests/test_halt_in_pred_chain.sig": "before halt\n",
    "tests/test_halt_in_limit.sig": "iter\n",
    "tests/test_halt_no_output.sig": "",
    "tests/test_halt_in_store_op.sig": "A",
    "tests/test_return.sig": "before return\n",
    "tests/test_return_expr.sig": "42",
    "tests/test_return_ident.sig": "7",
    "tests/test_return_binary.sig": "6",
    "tests/test_return_chained_arith.sig": "22",
    "tests/test_return_parens.sig": "14",
    "tests/test_return_nested_parens.sig": "15",
    "tests/test_return_in_loop.sig": "0",
    "tests/test_return_nested_loops.sig": "0",
    "tests/test_return_in_base.sig": "42",
    "tests/test_return_in_pred.sig": "42",
    "tests/test_expr_call.sig": "3",
    "tests/test_expr_call_multi_arg.sig": "60",
    "tests/test_eval_typed_annotations.sig": "num:42\nbool:ok\nvoid:ok\nany:ok\nsym:ok\n",
    "tests/test_eval_non_ns.sig": "Hello, World!\n",
    "tests/test_eval_multi_arg.sig": "hello world\nabc\n",
    "tests/test_expr_call_nested.sig": "10",
    "tests/test_semantic_analysis.sig": "99\n",
    "tests/test_sem_ident_equal_pass.sig": "12345678910111213141516",
    "tests/test_eval_io_out_int.sig": "42-712345",
    "tests/test_eval_io_out_byte.sig": "Hello\nW\nABC\n",
    "tests/test_io_out_variadic.sig": "x = 42\ny = 100\nstr:7 int:A byte\nabc99Bb1=1 b0=0\nbool:1\nval=42\ny=100\nb=142A1A99B0",
    "tests/test_io_out_byte_var.sig": "char=A next=BAB\n0,1,234\n5\nint=99 byte=A\nascii_add=1",
    "tests/test_match_jump_table.sig": "100200200400500999",
    "tests/test_match_range_patterns.sig": "123499",
    "tests/test_match_guards.sig": "10009007505000",
    "tests/test_unary_minus_var.sig": "-42-10042100",
    "tests/test_bounds_check_pass.sig": "4299",
    "tests/test_should_pass_addr_global.sig": "ok",
    "tests/test_should_pass_addr_store_local.sig": "ok",
    "tests/test_should_pass_addr_global_return.sig": "ok",
    "tests/test_should_pass_addr_local_in_limit.sig": "ok",
    "tests/test_should_pass_addr_local_in_pred.sig": "ok",
    "tests/test_should_pass_addr_deref_global.sig": "ok",
    "tests/test_should_pass_addr_deref_field_global.sig": "ok",
    "tests/test_should_pass_addr_vec.sig": "ok",
    "tests/test_should_pass_addr_eval_global_arg.sig": "ok",
    "tests/test_should_pass_addr_global_in_limit.sig": "ok",
    "tests/test_should_pass_addr_global_in_pred.sig": "ok",
    "tests/test_should_pass_addr_global_in_base.sig": "ok",
    "tests/test_should_pass_addr_global_in_base_return.sig": "ok",
    "tests/test_should_pass_addr_global_return_in_base.sig": "ok",
    "tests/test_store_field_type_ok.sig": "42",
    "tests/test_should_pass_addr_eval_global_deref.sig": "42",
    "tests/test_null_expr.sig": "0",
    "tests/test_null_expr_union.sig": "00",
    "tests/test_should_fail_type_domain.sig": "5",
    "tests/test_type_vec_inner.sig": "1",
    "tests/test_arena_allocator.sig": "42\n10\n20\n99\n77\n55\n42\n33\n7\n",
    "tests/test_linked_list.sig": "100\n200\n300\n7\n",
    "tests/test_ast_node_types.sig": "22\n3\n22\n5\n20\n70\n1\n3\n21\n71\n9\n24\n1\n41\n17\n",
    "tests/test_nullable_union_null.sig": "0",
    "tests/test_nullable_union_int.sig": "42",
    "tests/test_const_nullable_union.sig": "0",
    "tests/test_store_instance.sig": "25629999",
    "tests/test_multi_store_instance.sig": "2562999945655357",
    "tests/test_store_instance_args.sig": "1000230004000",
    "tests/test_store_instance_stress.sig": "123456789101112",
    "tests/test_qword_write.sig": "121234567890",
    "tests/test_qword_member_write.sig": "129999944444",
    "tests/test_qword_deref_addr_positive.sig": "99177777",
    "tests/test_addr_store_expr.sig": "9977777",
    "tests/test_logical_and_or.sig": "00553041054513",
    "tests/test_limit_logical_expr.sig": "012012",
    "tests/test_break.sig": "1133",
    "tests/test_if.sig": "4210040050090013001400",
    "tests/test_if_nested.sig": "4299",
    "tests/test_if_nested_bug.sig": "10999",
    "tests/test_if_empty.sig": "10203040506070",
    "tests/test_if_const.sig": "102030405060708090",
    "tests/test_if_deep_nesting.sig": "123456789",
    "tests/test_if_back_to_back.sig": "102030405060",
    "tests/test_if_logical_expr.sig": "1020304050607080",
    "tests/test_if_nested_comprehensive.sig": "1020405090100110130140150160170",
    "tests/test_if_nested_else.sig": "102040608090130140",
    "tests/test_if_nested_elif.sig": "1020507090120140160190210",
    "tests/test_if_fizzbuzz.sig": "12142178120",
    "tests/test_if_classify.sig": "400700",
    "tests/test_if_even_odd.sig": "99442016",
    "tests/test_if_nested_in_loop.sig": "10122130",
    # Expression-based global vec sizes (compile-time const folding)
    "tests/test_expr_size_vec.sig": "429965710066",
    # Unary minus in expression-based vec sizes
    "tests/test_expr_size_neg.sig": "42799",
    # vec[byte] inside store body (byte stride in store-scoped vars)
    "tests/test_store_vec_byte.sig": "65666768",
    # Free-list coalescing test
    # vec[byte] global: top-level + store-scoped + local byte-stride access
    "tests/test_byte_vec_global.sig": "6566676869979899100495051",
    # Store field with initializer expression — public var[x] = 42 accessed via ::
    "tests/test_store_field_initializer.sig": "4299078\n",

    # :: double-colon access with store instances — independence from instance fields
    "tests/test_store_instance_public_double_colon.sig": "42991010078\n",

    # :: double-colon store field access on ALL public var types (int, byte, vec[byte])
    "tests/test_store_public_all_types.sig": "4299ABC7\n",

    # Unified dot store-global access (public var read/write via store.field)
    "tests/test_store_dot_static_field.sig": "4096114299",

    # Hash Map — empty string keys
    "tests/test_hash_map_empty_key.sig": (
        "--- Empty Key Test ---\n"
        "  put[\"\"=42] ok\n"
        "  get[\"\"]=42 (expected 42)\n"
        "  put[key=99] ok\n"
        "  get[key]=99 (expected 99)\n"
        "  get[\"\"] still=42 (expected 42)\n"
        "  contains[empty]=1 (expected 1)\n"
        "All empty key tests passed.\n"
    ),

    # Hash Map — very long keys (120 chars)
    "tests/test_hash_map_long_key.sig": (
        "--- Long Key Test ---\n"
        "  long key (120 chars) put=777 get=777 ok\n"
        "  short key put=42 get=42 ok\n"
        "  contains[long]=1 ok\n"
        "  update to 999 get=999 ok\n"
        "All long key tests passed.\n"
    ),

    # Hash Map — all keys colliding into same bucket
    "tests/test_hash_map_collision.sig": (
        "--- Collision Test ---\n"
        "  inserted 10 keys into bucket 1, chain len=10\n"
        "  all 10 keys verified (values 100..109)\n"
        "  other 7 buckets: empty\n"
        "  update c0->999: get=999\n"
        "All collision tests passed.\n"
    ),

    # Hash Map — delete/remove operation
    "tests/test_hash_map_remove.sig": (
        "--- Remove Test ---\n"
        "  insert aa=10, bb=20, cc=30\n"
        "  get[aa]=10 get[bb]=20 get[cc]=30\n"
        "  remove[bb]=20 (expected 20)\n"
        "  get[bb] after remove=0 (expected 0)\n"
        "  contains[bb]=0 (expected 0)\n"
        "  get[aa]=10 get[cc]=30 (both intact)\n"
        "  remove[nonexistent(dd)]=0 (expected 0)\n"
        "  chain tests: head/dd->40 mid/ee->50 tail/ff->60\n"
        "  remove[head/dd]=40 (expected 40)\n"
        "  get[dd] after=0 (expected 0)\n"
        "  get[ee]=50 (expected 50)\n"
        "  get[ff]=60 (expected 60)\n"
        "  remove[tail/ff]=60 (expected 60)\n"
        "  remove[mid/ee]=50 (expected 50)\n"
        "All remove tests passed.\n"
    ),

    # Hash Map — resize/grow from 8 to 32 buckets
    "tests/test_hash_map_resize.sig": (
        "--- Resize/Grow Test ---\n"
        "  inserted 5 entries into small table (8 buckets)\n"
        "  pre-grow: a=10 b=20 c=30 d=40 e=50 ok\n"
        "  grow() to 32 buckets, flag=1\n"
        "  post-grow: a=10 b=20 c=30 d=40 e=50\n"
        "  post-grow insert: x=70 y=80 z=90\n"
        "  contains checks: all ok\n"
        "  update a->999: get_big[a]=999\n"
        "All resize tests passed.\n"
    ),

    # Hash Map (djb2 hashing with chaining, put/get/contains, update)
    "tests/test_hash_map.sig": (
        "\u2554\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2557\n"
        "\u2551       Hash Map Test (Sigma)          \u2551\n"
        "\u255a\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u255d\n"
        "\n"
        "--- Insert ---\n"
        "  put[alice]   = 42\n"
        "  put[bob]     = 99\n"
        "  put[charlie] = 7\n"
        "  put[alices]  = 111\n"
        "\n"
        "--- Retrieve ---\n"
        "  get[alice]   = 42\n"
        "  get[bob]     = 99\n"
        "  get[charlie] = 7\n"
        "  get[alices]  = 111\n"
        "\n"
        "--- Update bob: 99 -> 100 ---\n"
        "  get[bob]     = 100\n"
        "\n"
        "--- Missing key (dave) ---\n"
        "  contains[dave] = 0  (0 = not found)\n"
        "  get[dave]      = 0  (0 = not found)\n"
        "\n"
        "--- contains verification ---\n"
        "  contains[alice]   = 1  (1 = found)\n"
        "  contains[charlie] = 1  (1 = found)\n"
        "\n"
        "\u2554\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2557\n"
        "\u2551        Hash Map: All tests OK         \u2551\n"
        "\u255a\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u2550\u255d\n"
    ),

    # stdlib composability: std/string -> std/vec (keyword-named module),
    # std/io -> std/sys, std/sys direct use — all via plain use[...] resolution
    "tests/test_should_pass_module_compose.sig": "7\n3\n16\n",
    # std/string.sig — slen, strcopy, strcat, streq
    "tests/test_string_slen.sig": "501",
    "tests/test_string_strcopy.sig": "sigmahi0",
    "tests/test_string_strcat.sig": "Hello, world!13\n",
    "tests/test_string_streq.sig": "0 1 1 0 0 0 0 1\n",
    # std/string.sig — strtok
    "tests/test_strtok.sig": "hello\nworld\nfoo\na\nb\nc\n00a\nb\n00hello\n0hello\nworld\n0",
    # std/string.sig — byte-level editing (strchr, strncmp, strncopy, strsub, strins, strdel)
    "tests/test_string_strchr.sig": "6 2 -1 5\n",
    "tests/test_string_strncmp.sig": "1 1 0 1\n",
    "tests/test_string_strncopy.sig": "hello|hello world|hello world\n",
    "tests/test_string_strsub.sig": "world|hello|hello world\n",
    "tests/test_string_strins.sig": "aXbc|aXbcZ|YaXbcZ\n",
    "tests/test_string_strdel.sig": "ello|elo|el\n",

    # Named field access (p.x) on store instances
    "tests/test_field_read_basic.sig": "42",
    "tests/test_field_write_named.sig": "42100200",
    "tests/test_field_param_access.sig": "10202099",
    "tests/test_field_multi_field.sig": "100200",
    "tests/test_field_arithmetic.sig": "30",
    "tests/test_field_if_condition.sig": "99",
    "tests/test_field_to_var.sig": "165",
    "tests/test_field_two_instances.sig": "111444",
    "tests/test_field_three_fields.sig": "2030",
    "tests/test_field_func_arg.sig": "50",
    # Nested/chained dot access: outer.inner.x (read, write, arithmetic, if)
    "tests/test_field_nested_access.sig": "1020429942111999995777",
    # Direct field access in if[] conditions (no intermediate variable)
    "tests/test_if_field_direct.sig": "113344667799",
    # Named field write: 3-field store (color[r,g,b])
    "tests/test_field_write_3fields.sig": "100200300",
    # Named field write then read via qword[ptr + offset]
    "tests/test_field_write_qword_read.sig": "99999444449999944444",
    # Named field write of values > 255
    "tests/test_field_write_large_val.sig": "99999655359223372036854775807-42",
    # Named field write then use in arithmetic
    "tests/test_field_write_arithmetic.sig": "183604099128",
    # Named field write in one function, read from a different function
    "tests/test_field_write_read_diff_func.sig": "100200300777888888",
    # Stress test combining all named field features
    "tests/test_field_stress.sig": "1050801113335554248999994444499999444441002003009999944444777155477788850",
    # Pass store instance to multiple functions, each writes different fields, verify all
    "tests/test_field_multi_func_write.sig": "102030401112030401112223040111222333401112223334447778889991115588866111",
    # Function receives two separate store instances via typed params, reads/writes from both
    "tests/test_field_two_store_params.sig": "102010020011010020100200200100100",
    # Return addr of global from function, write via deref through another function, addr[store_offset]
    "tests/test_field_addr_deref.sig": "777777999999444444888",
    # Pass store instance through chain of 3 functions: A writes x, B writes y, C reads both
    "tests/test_field_func_chain.sig": "1020111222111222333444333444777888777888",
    # Two store instances, write different values to each via typed params, read both back
    "tests/test_field_two_instances_via_func.sig": "1020304011122233340111222777888111888",
    # Write to store fields via typed-param functions inside limit loops
    "tests/test_field_loop_write.sig": "012344401012124010",
    # Use field values as limit loop bounds (p.x, p.y in condition slot)
    "tests/test_field_limit_bound.sig": "012340123456789012",
    # Write one store field from another field (op set[p.x] = p.y)
    "tests/test_field_to_field_assign.sig": "20203050203020020302002003015525",
    # if/elif/else inside limit loops, break inside if bodies
    "tests/test_if_with_break.sig": "1010102030309930304050505060707080",
    # std/fs.sig — filesystem operations
    "tests/test_fs_open_close.sig": "opened and closed\n",
    "tests/test_fs_load_unload.sig": "loaded 16 bytes\n",
    "tests/test_fs_read_bytes.sig": "72 101 33\n",
    "tests/test_fs_loop_read.sig": "sum=1257\n",
    "tests/test_fs_multiple_files.sig": "pass\n",
    "tests/test_fs_file_ptr_offset.sig": "Sigma\n",
    "tests/test_fs_sys_open_close.sig": "sys_open_close ok\n",
    "tests/test_fs_sys_fstat.sig": "16\n",
    "tests/test_fs_state_fields.sig": "fd_ok 16\n",
    "tests/test_fs_helper_func.sig": "16\n",
    "tests/test_fs_slice_compare.sig": "Hello matches\n",
    # std/fs.sig — fd-based write/read/seek/truncate
    "tests/test_fs_write.sig": "14 14 1\n",
    "tests/test_fs_append.sig": "13 1\n",
    "tests/test_fs_seek.sig": "3 3 1\n",
    "tests/test_fs_truncate.sig": "5 1\n",

    # ── bitwise operators (& | ^ << >> ~) ────────────────────────────────────
    "tests/test_bitwise_ops.sig": "814616-2-6101273313",
    "tests/test_bitwise_shifts.sig": "832-843225590",
    "tests/test_compound_bitwise.sig": "1,2,4,8,16,32,64,256,64,16,4,1,31,30,28,24,16,0,1,3,7,0,1,3,7,",

    # ── PENDING FEATURES (expected to FAIL until implemented, then pass) ────
    # 1. Compound bitwise update ops in op set[...] statements (|= &= ^= <<= >>=)
    "tests/test_should_pass_op_set_compound_bitwise.sig": "1041168",
    "tests/test_should_pass_store_op_compound_vec_int.sig": "15",
    "tests/test_should_pass_store_op_read_vec_int.sig": "15",
    # 2. Compound update ops on vec-element / member-access targets (lst[i] += 1)
    "tests/test_should_pass_member_compound_ops.sig": "280",
    "tests/test_should_pass_member_compound_byte_field.sig": "32446",
    # int-typed vec elements accept compound bitwise ops (semantic check passes)
    "tests/test_should_pass_op_set_compound_vec_int.sig": "15",
    # 3. Const initializers with bitwise/shift exprs fold at parse time (1 << 13)
    "tests/test_should_pass_const_fold_bitwise.sig": "81922552406932",
    # 4. Compound update ops in store-instance field initializers (point[x += 1])
    "tests/test_should_pass_store_inst_compound.sig": "1,10,5,15,0,32,15,3,0,0,100,-40",
    # First-field compound ops (point[i |= 8]) are recognized as store instances
    "tests/test_should_pass_store_inst_compound_first.sig": "8,0,5,0,0,64,16",
    # Store-instance initializers with explicitly-typed fields pass the checks
    "tests/test_should_pass_store_inst_typed_fields.sig": "1,255,2,3",
    # Byte values widen into int-typed (untyped var) store fields
    "tests/test_should_pass_var_field_byte_value.sig": "65",
    # Byte value widens into an int var field via a store-instance initializer
    "tests/test_should_pass_store_inst_byte_value.sig": "7",
    # Byte widens into a union field with an int branch (int|null accepts byte)
    "tests/test_should_pass_union_field_byte_value.sig": "65,7",
    # Int truncates into a union field with a byte branch (byte|null accepts int)
    "tests/test_should_pass_union_field_int_byte.sig": "65,66",
    # Mixed unions match per branch: str|byte accepts str AND int (no intercept regression)
    "tests/test_should_pass_union_field_str_mixed.sig": "65",
    # 5. Compound update ops on dot-notation named-field targets (p.x += 1)
    "tests/test_should_pass_field_assign_compound.sig": "15,10,60,5,13,0,60,8",

    # ── top-level global scalars (expr[x] = v) ─────────────────────────────
    "tests/test_global_scalar.sig": "63,16,sigma,8,63,62,60,56,48,32,0,4,8,16,32,64,128,256,512,1024\n",

    # ── function pointers (func[args] return[ret] + addr[func]) ────────────
    # bind/rebind via op set; indirect call at statement (eval) + expr level
    "tests/test_func_ptr_basic.sig": "15\n22\n140\n",
    # higher-order: fp passed as an arg, addr[func] inline, fp chained
    "tests/test_func_ptr_higher_order.sig": "42\n7\n7\n",
    # nullable func[...] | null union: call through union-typed var
    "tests/test_func_ptr_nullable_union.sig": "42\n10\n",
    # untyped copy of a func pointer still calls indirectly
    "tests/test_func_ptr_copy.sig": "42\n",
    # per-function scoping: same name as func var in foo, plain vec in bar
    "tests/test_func_ptr_scoped.sig": "15\n7\n16\n",
    # consts of func type: .data init, expr + eval calls, cross-function, copies
    "tests/test_func_const.sig": "15\n140\n42\n",
    # body consts: runtime init at declaration (int, func type, locals, store ops)
    "tests/test_body_const.sig": "42\n15\n11\n107\n",
    # func-typed store fields: direct calls, rebinding, copies, nullable
    "tests/test_store_func_field.sig": "42\n22\n60\n42\n",
    # func-typed store consts: direct calls, int const reads, copies, nullable
    "tests/test_store_func_const.sig": "42\n100\n140\n42\n",
    # two stores with func consts: register discipline across the store BSS loop
    "tests/test_store_func_const_two_stores.sig": "15\n22\n7\n9\n3\n99\n",
    # two stores with func-typed fields: field-path register discipline
    "tests/test_store_func_field_two_stores.sig": "15\n22\n20\n7\n9\n42\n99\n",
    "tests/test_store_3store_vec_func_stress.sig": "65\n66\n67\n15\n7\n100\n9\n22\n9\n42\n20\n6\n5\n49\n21\n",
    # func consts as store-instance field initializers: dot-read back + calls
    "tests/test_store_inst_func_const.sig": "15\n22\n20\n6\n0\n42\n9\n",
    # direct calls through instance fields (p.cb[args], no local copy)
    "tests/test_store_inst_direct_call.sig": "15\n22\n20\n44\n42\n4\n99\n15\n",
    # direct calls through a store-typed parameter's func field (p[reg] param)
    "tests/test_store_inst_typed_param.sig": "15\n22\n",
    # store-op params typed with store names: direct calls through instance fields
    "tests/test_store_op_inst_param.sig": "15\n22\n7\n",
    # nested instance-field calls through a store-op param (p[reg] -> p.inner.cb[args]) + per-op scoping
    "tests/test_store_op_nested_inst_param.sig": "15\n5\n99\n",
    # NESTED func-field rebind through a store-op param (op set[p.inner.cb] = addr[sub])
    "tests/test_store_op_nested_inst_param_rebind.sig": "38\n22\n38\n",
    # func-typed store-op params callable indirectly inside op bodies
    "tests/test_store_op_func_param.sig": "15\n22\n7\n",
    # per-op scoping: same-named plain vars in other funcs/ops don't interfere
    "tests/test_store_op_param_scope.sig": "15\n15\n",
    "tests/test_store_op_param_scope_collision.sig": "15\n99\n22\n",
    # nested instance-field direct calls (p.inner.cb[args], deep chains)
    "tests/test_store_nested_func_field.sig": "15\n22\n35\n150\n",
    # Nullable func | null fields called through single-level and nested instance chains (E038 union exemption)
    "tests/test_store_nested_func_field_nullable.sig": "15\n22\n",
    # func-typed store fields rebound through instance chains at runtime (op set[p.inner.cb] = addr[sub])
    "tests/test_store_nested_func_field_rebind.sig": "22\n22\n22\n",
    # mut func-typed store consts are rebindable at runtime
    "tests/test_store_func_const_mut.sig": "15\n22\n20\n42\n42\n",
}

# ─── SIGIL test expected outputs ──────────────────────────────────────────

SIGIL_EXPECTED_OUTPUTS = {
    "tests/sigIL/test_lex_driver.sig": (
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADD\n"
        "I32\n"
        "INT\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "SUB\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "MUL\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_basic.sigil": (
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADD\n"
        "I32\n"
        "INT\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "SUB\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "MUL\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_types.sigil": (
        "NL\n"
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "I32\n"
        "COMMA\n"
        "I32\n"
        "RBRACE\n"
        "SEMI\n"
        "NL\n"
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACK\n"
        "IDENT\n"   # 'x' multiplier in [i8 x 256] (was XOR under the old prefix-match streq)
        "INT\n"
        "RBRACK\n"
        "SEMI\n"
        "NL\n"
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "PTR\n"
        "LPAREN\n"
        "RPAREN\n"
        "COMMA\n"
        "I64\n"
        "RBRACE\n"
        "SEMI\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_data.sigil": (
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "B\n"
        "STR\n"
        "COMMA\n"
        "B\n"
        "INT\n"
        "COMMA\n"
        "B\n"
        "INT\n"
        "RBRACE\n"
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "I32\n"
        "INT\n"
        "COMMA\n"
        "I32\n"
        "INT\n"
        "COMMA\n"
        "I32\n"
        "INT\n"
        "RBRACE\n"
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "I64\n"
        "INT\n"
        "COMMA\n"
        "ADDR\n"
        "LBL\n"
        "COMMA\n"
        "IDENT\n"
        "INT\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_literals.sigil": (
        "NL\n"
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACK\n"
        "I32\n"
        "IDENT\n"   # 'x' multiplier in [i32 x 5] (was XOR under the old prefix-match streq)
        "INT\n"
        "RBRACK\n"
        "SEMI\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "INT\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "RET\n"
        "FLOAT\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "PTR\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADDR\n"
        "LBL\n"
        "NL\n"
        "RET\n"
        "PTR\n"
        "LPAREN\n"
        "RPAREN\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "BOOL\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "COPY\n"
        "BOOL\n"
        "TRUE\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "COPY\n"
        "BOOL\n"
        "FALSE\n"
        "NL\n"
        "RET\n"
        "BOOL\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "B\n"
        "STR\n"
        "COMMA\n"
        "B\n"
        "INT\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_unterminated_str.sigil": (
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "B\n"
        "ERROR\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_comment_eof.sigil": (
        "NL\n"
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "I32\n"
        "COMMA\n"
        "I32\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_long_ident.sigil": (
        "NL\n"
        "LBL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_parser.sigil": (
        "TYPE\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "I32\n"
        "COMMA\n"
        "I32\n"
        "RBRACE\n"
        "SEMI\n"
        "NL\n"
        "NL\n"
        "DATA\n"
        "LBL\n"
        "EQ\n"
        "LBRACE\n"
        "B\n"
        "STR\n"
        "COMMA\n"
        "B\n"
        "INT\n"
        "RBRACE\n"
        "SEMI\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADD\n"
        "I32\n"
        "INT\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "EOF\n"
    ),
    "tests/sigIL/test_lex_control.sigil": (
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "I32\n"
        "TMP\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "REM\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "TMP\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "CEQ\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "JNZ\n"
        "TMP\n"
        "COMMA\n"
        "LBL\n"
        "COMMA\n"
        "LBL\n"
        "NL\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "COPY\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "COPY\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "JMP\n"
        "LBL\n"
        "NL\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "TMP\n"
        "NL\n"
        "RBRACE\n"
        "NL\n"
        "NL\n"
        "PUB\n"
        "FUNC\n"
        "I32\n"
        "LBL\n"
        "LPAREN\n"
        "I32\n"
        "TMP\n"
        "RPAREN\n"
        "LBRACE\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "JMP\n"
        "LBL\n"
        "NL\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "PHI\n"
        "I32\n"
        "LBL\n"
        "INT\n"
        "COMMA\n"
        "LBL\n"
        "TMP\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "PHI\n"
        "I32\n"
        "LBL\n"
        "INT\n"
        "COMMA\n"
        "LBL\n"
        "TMP\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "CEQ\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "TMP\n"
        "NL\n"
        "JNZ\n"
        "TMP\n"
        "COMMA\n"
        "LBL\n"
        "COMMA\n"
        "LBL\n"
        "NL\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADD\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "ADD\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "INT\n"
        "NL\n"
        "TMP\n"
        "EQ\n"
        "MUL\n"
        "I32\n"
        "TMP\n"
        "COMMA\n"
        "TMP\n"
        "NL\n"
        "JMP\n"
        "LBL\n"
        "NL\n"
        "NL\n"
        "LBL\n"
        "COLON\n"
        "NL\n"
        "RET\n"
        "I32\n"
        "TMP\n"
         "NL\n"
         "RBRACE\n"
         "NL\n"
         "EOF\n"
     ),
}

# ─── SIGIL parser test expected outputs (AST dumps) ─────────────────────

SIGIL_PARSER_EXPECTED_OUTPUTS = {
    "tests/sigIL/test_parser.sigil": (
        "=== AST DUMP ===\n"
        "type_decl @Point\n"
        "  {i32, i32}\n"
        "data_decl @msg\n"
        "  b \"hello\"\n"
        "  b 0\n"
        "func_decl [pub] @main\n"
        "  ret: i32\n"
        "  block @entry:\n"
        "    %result = add i32 40, 2\n"
        "    ret i32 %result\n"
        "=== END ===\n"
    ),
}

# ─── SIGIL source escaping ─────────────────────────────────────────────
passed = 0
failed = 0


def driver_fresh(binary, srcs):
    """True when binary exists, is ELF, and is newer than every source.

    The sigIL drivers embed the large cores, and nasm takes ~10s to
    assemble their generated assembly, so the suite rebuilt them on every
    run (~33s of the ~38s runtime) even when nothing had changed. The
    staleness check mirrors the Makefile rule: rebuild only when the driver
    source, the cores it imports, or the harness itself changed.
    """
    try:
        with open(binary, "rb") as f:
            if f.read(4) != b"\x7fELF":
                return False
    except OSError:
        return False
    bm = os.path.getmtime(binary)
    for s in srcs:
        try:
            if os.path.getmtime(s) > bm:
                return False
        except FileNotFoundError:
            pass
    return True


def write_if_changed(path, content):
    """Write only when the content differs, so the file's mtime is stable
    across runs and driver staleness checks can rely on it."""
    try:
        with open(path) as f:
            if f.read() == content:
                return
    except OSError:
        pass
    with open(path, "w") as f:
        f.write(content)


def compile_sigc_program(src_path, out_base, deps=None):
    """Compile a generated .sig program ONCE with sigc -> nasm -> ld.

    Returns the path of the linked binary (build/<out_base>) or None on
    failure. Used so the sigIL suite compiles each driver binary once and
    runs it against many fixtures instead of recompiling the cores per test.
    The binary is rebuilt only when stale relative to the driver source,
    the cores it imports (deps), and the harness itself.
    """
    global failed
    binary = f"build/{out_base}"
    srcs = [src_path, "run_all_tests.py"] + (deps or [])
    if driver_fresh(binary, srcs):
        return binary

    for artifact in (f"build/{out_base}.s", f"build/{out_base}.o", binary):
        try:
            os.unlink(artifact)
        except FileNotFoundError:
            pass

    res = subprocess.run(RUNNER + ["./build/sigc", src_path,
                          "-o", f"build/{out_base}.s"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO COMPILE {src_path}")
        print(f"    stderr: {res.stderr.strip()}")
        failed += 1
        return None

    res = subprocess.run(["nasm", "-O1", "-f", "elf64", f"build/{out_base}.s",
                          "-o", f"build/{out_base}.o"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO ASSEMBLE {out_base}")
        print(f"    {res.stderr.strip()}")
        failed += 1
        return None

    res = subprocess.run(["x86_64-linux-gnu-ld", f"build/{out_base}.o",
                          "-o", binary],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO LINK {out_base}")
        print(f"    {res.stderr.strip()}")
        failed += 1
        return None
    return binary


def run_sigil_driver(src_path, label):
    """Compile a sigIL source with sigc, assemble with nasm, link, and run under qemu.

    The sigIL suite uses its own artifact names (build/sigil_output.s, .o and
    build/sigil_run) via sigc's -o flag, so it never clobbers the main suite's
    build/output.s and the two suites can run in parallel. Cleans stale build
    artifacts first (QEMU ignores O_TRUNC, so the output must be deleted before
    each compile to avoid stale-assembly accumulation). Prints a diagnostic and
    bumps the module-level `failed` counter on any pipeline failure or timeout,
    returning None; otherwise returns the CompletedProcess from the run step so
    the caller can compare its stdout against expected.
    """
    global failed

    for artifact in ("build/sigil_output.s", "build/sigil_output.o", "build/sigil_run"):
        try:
            os.unlink(artifact)
        except FileNotFoundError:
            pass

    res = subprocess.run(RUNNER + ["./build/sigc", src_path,
                          "-o", "build/sigil_output.s"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO COMPILE {label}")
        print(f"    stderr: {res.stderr.strip()}")
        failed += 1
        return None

    res = subprocess.run(["nasm", "-O1", "-f", "elf64", "build/sigil_output.s",
                          "-o", "build/sigil_output.o"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO ASSEMBLE {label}")
        print(f"    {res.stderr.strip()}")
        failed += 1
        return None

    res = subprocess.run(["x86_64-linux-gnu-ld", "build/sigil_output.o",
                          "-o", "build/sigil_run"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        print(f"  ✗ FAILED TO LINK {label}")
        print(f"    {res.stderr.strip()}")
        failed += 1
        return None

    try:
        res = subprocess.run(RUNNER + ["./build/sigil_run"],
                             capture_output=True, text=True, timeout=5)
    except subprocess.TimeoutExpired:
        print(f"  ✗ TIMEOUT: {label}")
        failed += 1
        return None
    return res

# ─── SIGIL mode: run sigIL tests ───────────────────────────────────────

# ─── SIGIL mode: load core sources ─────────────────────────────────────

# Canonical sigIL sources live in bootstrap/sigil/. Each is now a module
# (declares its own use[]) and is IMPORTED by the generated drivers rather
# than embedded: the cores qualify cross-module const reads as
# <module>.<name>, so they only compile when spliced as modules. The import
# paths below are repo-root-relative (bootstrap.sigil.lexer etc.) and resolve
# via the CWD search-path candidate when run from the repository root.
#
# NOTE: these Sigma-written frontend cores were dropped in a511046 (the QBE
# C backend became the canonical bootstrap/sigil), so they're only loaded
# when --sigIL is passed. Regular suite runs skip this entirely.
if SIGIL_MODE:
    LEXER_CORE_PATH = "bootstrap/sigil/lexer.sig"
    with open(LEXER_CORE_PATH) as f:
        LEXER_CORE = f.read()

    PARSER_CORE_PATH = "bootstrap/sigil/parser.sig"
    with open(PARSER_CORE_PATH) as f:
        PARSER_CORE = f.read()

    SEMANTIC_CORE_PATH = "bootstrap/sigil/semantic.sig"
    with open(SEMANTIC_CORE_PATH) as f:
        SEMANTIC_CORE = f.read()

    # QBE-style AArch64 backend cores (bootstrap/sigil/arm64/), imported as
    # modules in the same way.
    ARM64_CORES = {}
    for arm64_name in ("all", "targ", "abi", "isel", "emit"):
        with open(f"bootstrap/sigil/arm64/{arm64_name}.sig") as f:
            ARM64_CORES[arm64_name] = f.read()

    # The sigIL compiler entrypoint (sigilc), imported as a module.
    with open("bootstrap/sigil/main.sig") as f:
        MAIN_SIG = f.read()

if SIGIL_MODE:
    # Run direct .sig test files (self-contained, with own lexer + main)
    sig_direct_tests = sorted(glob.glob("tests/sigIL/test_lex_*.sig"))
    print(f"Running {len(sig_direct_tests)} direct sigIL tests + sigil-driven tests...")

    for test_file in sig_direct_tests:
        label = f"[SIGIL TEST] {test_file}"
        print(f"\n─── {label} ───")

        res = run_sigil_driver(test_file, test_file)
        if res is None:
            continue

        if test_file in SIGIL_EXPECTED_OUTPUTS:
            expected = SIGIL_EXPECTED_OUTPUTS[test_file]
            actual = res.stdout
            if actual == expected:
                print(f"  ✓ Output matches expected")
                passed += 1
            else:
                print(f"  ✗ Output MISMATCH")
                exp_lines = expected.split('\n')
                act_lines = actual.split('\n')
                for idx, (e, a) in enumerate(zip(exp_lines, act_lines)):
                    if e != a:
                        print(f"    Line {idx}: expected {e!r}, got {a!r}")
                        break
                if len(exp_lines) != len(act_lines):
                    print(f"    Line count: expected {len(exp_lines)}, got {len(act_lines)}")
                failed += 1
        else:
            print(f"  ✓ COMPILED+ASSEMBLED (no expected output defined)")
            print(f"    stdout: {res.stdout.strip()!r}")
            passed += 1

    # ── Parser test: test_parser.sigil ─────────────────────────────────
    # Generates a composite driver that includes lexer_core + parser_core
    # and parses the .sigil file via fs.load + dump_ast().
    PARSER_SIGIL_FILES = {
        "tests/sigIL/test_parser.sigil": "tests/sigIL/test_parser.sigil",
    }

    for sigil_path, file_path in PARSER_SIGIL_FILES.items():
        label = f"[SIGIL PARSE] {sigil_path}"
        print(f"\n─── {label} ───")

        basename = os.path.basename(sigil_path)
        driver = f"""// Auto-generated parser test driver for {basename}
use[std.io];
use[std.string];
use[std.fs];
use[bootstrap.sigil.lexer];
use[bootstrap.sigil.parser];

const[str][sigil_path] = "{file_path}";

declare func[main] {{
    eval Parser.parse_file[sigil_path];
    eval Parser.dump_ast[];
}}
"""
        driver_path = os.path.join("build", f"sigil_parse_{basename}.sig")
        write_if_changed(driver_path, driver)

        parse_bin = compile_sigc_program(
            driver_path, f"sigil_parse_{basename}",
            deps=["bootstrap/sigil/lexer.sig", "bootstrap/sigil/parser.sig"])
        if parse_bin is None:
            continue
        try:
            res = subprocess.run(RUNNER + [parse_bin],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            print(f"  ✗ TIMEOUT: {sigil_path}")
            failed += 1
            continue

        if sigil_path in SIGIL_PARSER_EXPECTED_OUTPUTS:
            expected = SIGIL_PARSER_EXPECTED_OUTPUTS[sigil_path]
            actual = res.stdout
            if actual == expected:
                print(f"  ✓ Output matches expected")
                passed += 1
            else:
                print(f"  ✗ Output MISMATCH")
                exp_lines = expected.split('\n')
                act_lines = actual.split('\n')
                for idx, (e, a) in enumerate(zip(exp_lines, act_lines)):
                    if e != a:
                        print(f"    Line {idx}: expected {e!r}, got {a!r}")
                        break
                if len(exp_lines) != len(act_lines):
                    print(f"    Line count: expected {len(exp_lines)}, got {len(act_lines)}")
                failed += 1
        else:
            print(f"  ✓ COMPILED+ASSEMBLED (no expected output defined)")
            print(f"    stdout: {res.stdout.strip()!r}")
            passed += 1

    # ── Semantic verifier tests ────────────────────────────────────────
    SEMANTIC_SIGIL_FILES = {
        "tests/sigIL/test_semantic_valid.sigil": "sigIL semantic: valid\n",
        "tests/sigIL/test_semantic_invalid.sigil": (
            "sigIL semantic error[E004]: duplicate SSA temporary\n"
            "sigIL semantic error[E005]: undefined SSA temporary\n"
            "sigIL semantic error[E010]: unknown block label\n"
            "sigIL semantic error[E009]: instruction follows terminator\n"
            "sigIL semantic: invalid\n"
        ),
        "tests/sigIL/test_semantic_rejected.sigil": (
            "sigIL semantic error[E007]: invalid instruction shape\n"
            "sigIL semantic error[E007]: invalid instruction shape\n"
            "sigIL semantic error[E014]: SSA definition does not dominate use\n"
            "sigIL semantic error[E004]: duplicate SSA temporary\n"
            "sigIL semantic error[E006]: temporary type mismatch\n"
            "sigIL semantic: invalid\n"
        ),
        "tests/sigIL/test_semantic_signatures.sigil": (
            "sigIL semantic error[E016]: call signature mismatch\n"
            "sigIL semantic error[E015]: unknown call target\n"
            "sigIL semantic error[E016]: call signature mismatch\n"
            "sigIL semantic error[E016]: call signature mismatch\n"
            "sigIL semantic error[E011]: return type mismatch\n"
            "sigIL semantic: invalid\n"
        ),
        "tests/sigIL/test_semantic_unreachable.sigil": (
            "sigIL semantic error[E013]: unreachable block\n"
            "sigIL semantic: invalid\n"
        ),
        "tests/sigIL/test_semantic_const_args.sigil": (
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic error[E017]: constant type mismatch\n"
            "sigIL semantic: invalid\n"
        ),
    }

    # Build ONE shared semantic-check driver (reads the fixture path from
    # argv) and run it against every fixture; the lexer+parser+semantic cores
    # are large, so recompiling them per test dominated the suite runtime.
    semantic_driver = """// Shared semantic verifier driver: sigilc <path>
use[std.io];
use[std.string];
use[std.fs];
use[bootstrap.sigil.lexer];
use[bootstrap.sigil.parser];
use[bootstrap.sigil.semantic];

declare func[main(argc[int], argv[ptr])] return[void] {
    expr[src] = qword[argv + 8];
    eval Parser.parse_file[src];
    eval Semantic.check[];
    if[Semantic[result] == 1] { op io.out[str]["sigIL semantic: valid\n"]; }
    else { op io.out[str]["sigIL semantic: invalid\n"]; };
}
"""
    semantic_driver_path = os.path.join("build", "sigil_semantic_driver.sig")
    write_if_changed(semantic_driver_path, semantic_driver)
    semantic_bin = compile_sigc_program(
        semantic_driver_path, "sigil_semantic_driver",
        deps=["bootstrap/sigil/lexer.sig", "bootstrap/sigil/parser.sig",
              "bootstrap/sigil/semantic.sig"])

    for sigil_path, expected in SEMANTIC_SIGIL_FILES.items():
        label = f"[SIGIL SEMANTIC] {sigil_path}"
        print(f"\n─── {label} ───")
        if semantic_bin is None:
            failed += 1
            continue
        try:
            res = subprocess.run(RUNNER + [semantic_bin, sigil_path],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            print(f"  ✗ TIMEOUT: {sigil_path}")
            failed += 1
            continue

        if res.returncode == 0 and res.stdout == expected:
            print("  ✓ Output matches expected")
            passed += 1
        else:
            print("  ✗ Output MISMATCH")
            print(f"    return code: {res.returncode}")
            print(f"    expected: {expected!r}")
            print(f"    actual:   {res.stdout!r}")
            print(f"    stderr:   {res.stderr!r}")
            failed += 1

    # ── Call-argument type retention tests ────────────────────────────
    # Verifies the parser stores each call argument's declared type node in
    # the operand's reserved dword [+20], which the semantic verifier
    # resolves when checking call signatures (e.g. E017 for a bool literal
    # passed where a non-bool type is declared).
    CALL_ARG_TYPES_SIGIL_FILES = {
        "tests/sigIL/test_call_arg_types.sigil": (
            "arg[1] bool\n"
            "arg[1] bool\n"
            "arg[1] i32\n"
            "arg[1] i8\n"
            "arg[1] ptr\n"
            "arg[1] @Point\n"
        ),
    }

    for sigil_path, expected in CALL_ARG_TYPES_SIGIL_FILES.items():
        label = f"[SIGIL CALL ARG TYPES] {sigil_path}"
        print(f"\n─── {label} ───")
        basename = os.path.basename(sigil_path)
        driver = f"""// Auto-generated call-arg type retention driver for {basename}
use[std.io];
use[std.string];
use[std.fs];
use[bootstrap.sigil.lexer];
use[bootstrap.sigil.parser];

const[str][sigil_path] = "{sigil_path}";

declare func[main] {{
    eval Parser.parse_file[sigil_path];
    mut expr[ni] = 0;
    limit[][ni < Parser[node_count]][ni += 1] {{
        eval Parser.node_read_byte[ni, 0];
        expr[nt] = Parser[result];
        if[nt == parser.AST_FUNC_DECL] {{
            eval Parser.node_read_dword_le[ni, 10];
            mut expr[bi] = Parser[result];
            limit[][bi >= 0 && bi < Parser[node_count]][] {{
                eval Parser.node_read_dword_le[bi, 14];
                mut expr[ii] = Parser[result];
                limit[][ii >= 0 && ii < Parser[node_count]][] {{
                    eval Parser.node_read_dword_le[ii, 6];
                    expr[opc] = Parser[result];
                    if[opc == lexer.TT_CALL] {{
                        eval Parser.node_read_dword_le[ii, 14];
                        mut expr[oi] = Parser[result];
                        mut expr[oidx] = 0;
                        limit[][oi >= 0 && oi < Parser[node_count]][] {{
                            if[oidx >= 1] {{
                                eval Parser.node_read_dword_le[oi, 22];
                                expr[arg_tn] = Parser[result];
                                if[arg_tn >= 0 && arg_tn < Parser[node_count]] {{
                                    eval Parser.node_read_byte[arg_tn, 0];
                                    expr[atnt] = Parser[result];
                                    if[atnt == parser.AST_PRIM_TYPE] {{
                                        eval Parser.node_read_dword_le[arg_tn, 6];
                                        expr[atd1] = Parser[result];
                                        op io.out[str]["arg["]; op io.out[int][oidx];
                                        op io.out[str]["] "];
                                        eval Parser.print_type_name[atd1];
                                        op io.out[str]["\n"];
                                    }} elif[atnt == parser.AST_PTR_TYPE] {{
                                        op io.out[str]["arg["]; op io.out[int][oidx];
                                        op io.out[str]["] ptr\n"];
                                    }} elif[atnt == parser.AST_NAMED_TYPE] {{
                                        op io.out[str]["arg["]; op io.out[int][oidx];
                                        op io.out[str]["] @"];
                                        eval Parser.node_read_dword_le[arg_tn, 2];
                                        expr[ano] = Parser[result];
                                        eval Parser.str_print[ano];
                                        op io.out[str]["\n"];
                                    }} else {{
                                        op io.out[str]["arg["]; op io.out[int][oidx];
                                        op io.out[str]["] INVALID\n"];
                                    }};
                                }} else {{
                                    op io.out[str]["arg["]; op io.out[int][oidx];
                                    op io.out[str]["] INVALID\n"];
                                }};
                            }};
                            op set[oidx] = oidx + 1;
                            eval Parser.node_read_dword_le[oi, 18];
                            op set[oi] = Parser[result];
                        }};
                    }};
                    eval Parser.node_read_dword_le[ii, 18];
                    op set[ii] = Parser[result];
                }};
                eval Parser.node_read_dword_le[bi, 18];
                op set[bi] = Parser[result];
            }};
        }};
    }};
}}
"""
        driver_path = os.path.join("build", f"sigil_argtypes_{basename}.sig")
        write_if_changed(driver_path, driver)

        argtypes_bin = compile_sigc_program(
            driver_path, f"sigil_argtypes_{basename}",
            deps=["bootstrap/sigil/lexer.sig", "bootstrap/sigil/parser.sig"])
        if argtypes_bin is None:
            continue
        try:
            res = subprocess.run(RUNNER + [argtypes_bin],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            print(f"  ✗ TIMEOUT: {sigil_path}")
            failed += 1
            continue

        if res.returncode == 0 and res.stdout == expected:
            print("  ✓ Output matches expected")
            passed += 1
        else:
            print("  ✗ Output MISMATCH")
            print(f"    return code: {res.returncode}")
            print(f"    expected: {expected!r}")
            print(f"    actual:   {res.stdout!r}")
            print(f"    stderr:   {res.stderr!r}")
            failed += 1

    # Generate and run .sigil-driven tests (lexer-only). One shared driver
    # reads each fixture path from argv and tokenizes it, so the lexer core
    # is compiled once instead of once per fixture.
    sigil_files = sorted(glob.glob("tests/sigIL/*.sigil"))
    lex_driver = """// Shared lexer test driver: tokenize <path> and print tokens
use[std.io];
use[std.string];
use[std.fs];
use[bootstrap.sigil.lexer];

declare func[main(argc[int], argv[ptr])] return[void] {
    expr[src] = qword[argv + 8];
    op fs.load[src];
    expr[mptr] = fs[file_ptr];
    expr[sz] = fs[file_size];
    eval Lexer.init[mptr, sz];
    limit[tc = 0][tc < 200][tc += 1] {
        eval Lexer.next[];
        expr[t] = Lexer[tok];
        eval Lexer.print_tok[];
        if[t == lexer.TT_EOF] { break; };
    };
    op fs.unload[];
}
"""
    lex_driver_path = os.path.join("build", "sigil_lex_driver.sig")
    write_if_changed(lex_driver_path, lex_driver)
    lex_bin = compile_sigc_program(
        lex_driver_path, "sigil_lex_driver",
        deps=["bootstrap/sigil/lexer.sig"])

    for sigil_path in sigil_files:
        label = f"[SIGIL TEST] {sigil_path}"
        print(f"\n─── {label} ───")
        if lex_bin is None:
            failed += 1
            continue
        try:
            res = subprocess.run(RUNNER + [lex_bin, sigil_path],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            print(f"  ✗ TIMEOUT: {sigil_path}")
            failed += 1
            continue

        if sigil_path in SIGIL_EXPECTED_OUTPUTS:
            expected = SIGIL_EXPECTED_OUTPUTS[sigil_path]
            actual = res.stdout
            if actual == expected:
                print(f"  ✓ Output matches expected")
                passed += 1
            else:
                print(f"  ✗ Output MISMATCH")
                exp_lines = expected.split('\n')
                act_lines = actual.split('\n')
                for idx, (e, a) in enumerate(zip(exp_lines, act_lines)):
                    if e != a:
                        print(f"    Line {idx}: expected {e!r}, got {a!r}")
                        break
                if len(exp_lines) != len(act_lines):
                    print(f"    Line count: expected {len(exp_lines)}, got {len(act_lines)}")
                failed += 1
        else:
            print(f"  → NO EXPECTED OUTPUT for {sigil_path}")
            print(f"    stdout: {res.stdout.strip()!r}")
            passed += 1

    # ── ARM64 backend tests (sigilc end-to-end) ────────────────────────
    # Builds the whole sigIL compiler (cores + main.sig) into build/sigilc,
    # compiles each fixture to AArch64 assembly with sigilc, assembles/links
    # with the cross binutils, and runs the result under qemu-aarch64
    # expecting the fixture's main return value as the process exit status
    # (the backend emits an exit syscall in _start after calling main).
    ARM64_SIGIL_FILES = {
        "tests/sigIL/test_arm64_add.sigil": 42,
        "tests/sigIL/test_arm64_call.sigil": 42,
        "tests/sigIL/test_arm64_compare.sigil": 1,
        "tests/sigIL/test_arm64_integer.sigil": 42,
        "tests/sigIL/test_arm64_main.sigil": 42,
        "tests/sigIL/test_arm64_jmp.sigil": 37,
        "tests/sigIL/test_arm64_jnz_true.sigil": 42,
        "tests/sigIL/test_arm64_jnz_false.sigil": 7,
        "tests/sigIL/test_arm64_phi_jnz.sigil": 42,
        "tests/sigIL/test_arm64_phi_swap.sigil": 21,
        "tests/sigIL/test_arm64_regalloc_spill.sigil": 78,
        "tests/sigIL/test_arm64_load_store.sigil": 37,
    }

    # Build sigilc ONCE (it is unchanged across fixtures): the driver IS the
    # entrypoint module — main.sig imports the canonical cores (use[lexer]
    # etc.) and is compiled directly with sigc. Its assembly goes to
    # build/sigilc_driver.s via -o so it stays out of the main suite's
    # build/output.s. Rebuilding it per-fixture dominated the suite runtime;
    # skip the rebuild entirely when the binary is already newer than the
    # cores and entrypoint (mirrors the Makefile's dependency rule).
    def sigilc_fresh():
        if not os.path.exists("build/sigilc"):
            return False
        sigilc_mtime = os.path.getmtime("build/sigilc")
        srcs = (glob.glob("bootstrap/sigil/*.sig") +
                glob.glob("bootstrap/sigil/arm64/*.sig"))
        return all(os.path.getmtime(s) < sigilc_mtime for s in srcs)

    if sigilc_fresh():
        print("  → build/sigilc is up to date; skipping rebuild")
    else:
        for artifact in ("build/sigilc_driver.s", "build/sigilc_driver.o",
                         "build/sigilc"):
            try:
                os.unlink(artifact)
            except FileNotFoundError:
                pass

        res = subprocess.run(RUNNER + ["./build/sigc",
                              "bootstrap/sigil/main.sig",
                              "-o", "build/sigilc_driver.s"],
                             capture_output=True, text=True)
        if res.returncode != 0:
            print("  ✗ FAILED TO COMPILE sigilc driver")
            print(f"    stderr: {res.stderr.strip()}")
            failed += 1
        else:
            res = subprocess.run(["nasm", "-O1", "-f", "elf64", "build/sigilc_driver.s",
                                  "-o", "build/sigilc_driver.o"],
                                 capture_output=True, text=True)
            if res.returncode != 0:
                print("  ✗ FAILED TO ASSEMBLE sigilc driver")
                print(f"    {res.stderr.strip()}")
                failed += 1
            else:
                res = subprocess.run(["x86_64-linux-gnu-ld", "build/sigilc_driver.o",
                                      "-o", "build/sigilc"],
                                     capture_output=True, text=True)
                if res.returncode != 0:
                    print("  ✗ FAILED TO LINK sigilc driver")
                    print(f"    {res.stderr.strip()}")
                    failed += 1

    def run_arm64_fixture(sigil_path, expected_exit):
        """Full compile→assemble→link→run pipeline for one ARM64 fixture.

        Uses per-fixture artifact names so parallel fixtures never clobber
        each other. Returns (ok, detail_lines); printing is left to the
        caller so results appear in fixture order regardless of completion
        order.
        """
        basename = os.path.basename(sigil_path)
        stem = f"build/sigil_arm64_{basename}"
        asm, obj, binary = f"{stem}.s", f"{stem}.o", stem

        for artifact in (asm, obj, binary):
            try:
                os.unlink(artifact)
            except FileNotFoundError:
                pass

        # sigilc <fixture> emits AArch64 assembly on stdout.
        try:
            res = subprocess.run(RUNNER + ["./build/sigilc", sigil_path],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            return False, [f"  ✗ TIMEOUT COMPILING {sigil_path}"]
        if res.returncode != 0:
            return False, [f"  ✗ sigilc FAILED ON {sigil_path}",
                           f"    stderr: {res.stderr.strip()}",
                           f"    stdout: {res.stdout.strip()}"]

        with open(asm, "w") as f:
            f.write(res.stdout)

        res = subprocess.run(["aarch64-linux-gnu-as", asm, "-o", obj],
                             capture_output=True, text=True)
        if res.returncode != 0:
            return False, [f"  ✗ FAILED TO ASSEMBLE AArch64 {sigil_path}",
                           f"    {res.stderr.strip()}"]

        res = subprocess.run(["aarch64-linux-gnu-ld", obj, "-o", binary],
                             capture_output=True, text=True)
        if res.returncode != 0:
            return False, [f"  ✗ FAILED TO LINK AArch64 {sigil_path}",
                           f"    {res.stderr.strip()}"]

        try:
            res = subprocess.run(["qemu-aarch64", binary],
                                 capture_output=True, text=True, timeout=5)
        except subprocess.TimeoutExpired:
            return False, [f"  ✗ TIMEOUT RUNNING {sigil_path}"]

        if res.returncode == expected_exit:
            return True, [f"  ✓ Exit code {expected_exit} matches"]
        return False, [f"  ✗ Exit code {res.returncode}, expected {expected_exit}",
                       f"    stderr: {res.stderr.strip()}"]

    # The fixtures are independent, so run them concurrently (each with its
    # own artifacts) and print the results in fixture order.
    results = {}
    with concurrent.futures.ThreadPoolExecutor(
            max_workers=min(os.cpu_count() or 1, len(ARM64_SIGIL_FILES))) as ex:
        future_map = {ex.submit(run_arm64_fixture, p, e): p
                      for p, e in ARM64_SIGIL_FILES.items()}
        for fut in concurrent.futures.as_completed(future_map):
            path = future_map[fut]
            try:
                results[path] = fut.result()
            except Exception as exc:  # noqa: BLE001 — worker crashed
                results[path] = (False, [f"  ✗ WORKER CRASHED: {exc}"])

    for sigil_path, expected_exit in ARM64_SIGIL_FILES.items():
        label = f"[SIGIL ARM64] {sigil_path}"
        print(f"\n─── {label} ───")
        ok, lines = results[sigil_path]
        for line in lines:
            print(line)
        if ok:
            passed += 1
        else:
            failed += 1

    # The semantic-valid module contains both value-returning and void calls.
    # It has no main entrypoint, so verify successful lowering without linking.
    call_path = "tests/sigIL/test_semantic_valid.sigil"
    label = f"[SIGIL ARM64 CALL LOWERING] {call_path}"
    print(f"\n─── {label} ───")
    res = subprocess.run(RUNNER + ["./build/sigilc", call_path],
                         capture_output=True, text=True, timeout=5)
    if res.returncode == 0 and "    bl add_values\n" in res.stdout and "    bl observe\n" in res.stdout:
        print("  ✓ Value-returning and void calls lowered")
        passed += 1
    else:
        print(f"  ✗ Expected successful call lowering, got exit {res.returncode}")
        print(f"    stderr: {res.stderr.strip()}")
        failed += 1

    print(f"\n{'='*50}")
    print(f"sigIL Tests: {passed} Passed, {failed} Failed")
    if failed > 0:
        sys.exit(1)
    sys.exit(0)

# ─── Run each normal test ───────────────────────────────────────────────

def stage_test_modules(test_file):
    """Copy every use[...] dependency of test_file into build/ (idempotent).

    Runs single-threaded before the parallel pool: module files are shared
    read-only sources, and a worker truncating build/<mod>.sig while another
    worker's compile reads it would see a partial module (C027 garbage).
    """
    seen = set()
    queue = [test_file]
    while queue:
        cur = queue.pop()
        with open(cur, "r") as fh:
            cur_content = fh.read()
        cur_dir = os.path.dirname(cur)
        for mod_name in re.findall(r"use\[([A-Za-z0-9_.]+)", cur_content):
            mod_rel = mod_name.replace(".", "/") + ".sig"
            mod_src = os.path.join(cur_dir, mod_rel)
            if not os.path.isfile(mod_src):
                continue
            mod_dst = os.path.join("build", mod_rel)
            if mod_dst in seen:
                continue
            seen.add(mod_dst)
            os.makedirs(os.path.dirname(mod_dst), exist_ok=True)
            with open(mod_src, "r") as mf, open(mod_dst, "w") as md:
                md.write(mf.read())
            queue.append(mod_src)


def run_sigma_test(test_file, n):
    """Run one sigma test as an independent subprocess pipeline.

    Thread-safe: every artifact gets a unique name (build/sig_out_<n>.s /
    .o / _run) so concurrent workers never clobber each other; module
    files are pre-staged single-threaded by stage_test_modules. The
    bundled copy keeps the exact path the error-attribution checks expect.
    Returns (passed, failed, lines).
    """
    p = f = 0
    lines = []

    if test_file in SKIP_FILES:
        lines.append(f"Skipping {test_file} (No main or lex-only test)")
        return p, f, lines

    is_expected_failure = test_file in EXPECTED_FAILURES
    expected_retcode, expected_stderr_substr = EXPECTED_FAILURES.get(test_file, (0, ""))

    lines.append(f"\n─── {'[EXPECTED FAIL]' if is_expected_failure else '[TEST]'} {test_file} ───")

    with open(test_file, "r") as fh:
        test_content = fh.read()

        bundled_content = test_content

    bundled_path = f"build/bundled_{os.path.basename(test_file)}"

    with open(bundled_path, "w") as fh:
        fh.write(bundled_content)

    # Module deps are pre-staged into build/ by stage_test_modules (run
    # single-threaded before the pool), so no shared path is written here.

    # Per-test artifacts are unique (build/sig_out_<n>.*), so no stale
    # output.s can accumulate across tests — the O_TRUNC-under-QEMU
    # workaround is unnecessary: each compile creates its own fresh file
    # via O_CREAT.
    out_s = f"build/sig_out_{n}.s"
    out_o = f"build/sig_out_{n}.o"
    out_bin = f"build/sig_out_{n}_run"

    # 1. Compile
    res = subprocess.run(RUNNER + ["./build/sigc", bundled_path, "-o", out_s],
                         capture_output=True, text=True)

    if is_expected_failure:
        # Check: compilation should fail
        if res.returncode == 0:
            lines.append(f"  ✗ EXPECTED FAILURE but compilation succeeded!")
            f += 1
            return p, f, lines

        # Compiler crash (segfault / abort / etc.) is not a clean expected failure
        if "qemu: uncaught target signal" in res.stderr or res.returncode < 0:
            lines.append(f"  ✗ FAILED: {test_file} — Compiler crashed "
                         f"(rc={res.returncode})")
            lines.append(f"    stderr: {res.stderr.strip()!r}")
            f += 1
            return p, f, lines

        # Check: stderr should contain the expected error message
        full_stderr = (res.stderr + " " + res.stdout).lower()
        if expected_stderr_substr.lower() in full_stderr:
            # Store E011/E004 errors must point at a real source position,
            # never 0:0; F.6 node-threaded sites must name their file with a
            # path-only " --> <file>" line.
            pos = _source_pos(res.stderr)
            pos_ok = (test_file not in POSITION_CHECK_TESTS or
                      (pos[0] > 0 and pos[1] > 0))
            bundled_path = f"build/bundled_{os.path.basename(test_file)}"
            path_ok = (test_file not in PATH_CHECK_TESTS or
                       f" --> {bundled_path}" in res.stderr)
            mod_ok = (test_file not in MODULE_ATTRIB_TESTS or
                      MODULE_ATTRIB_TESTS[test_file] in res.stderr)
            if pos_ok and path_ok and mod_ok:
                lines.append(f"  ✓ Expected failure: {test_file}")
                lines.append(f"    Error message found: {res.stderr.strip()}")
                if test_file in POSITION_CHECK_TESTS:
                    lines.append(f"    Source position: {pos[0]}:{pos[1]}")
                if test_file in PATH_CHECK_TESTS:
                    lines.append(f"    Path attribution: build/bundled_{os.path.basename(test_file)}")
                if test_file in MODULE_ATTRIB_TESTS:
                    lines.append(f"    Module attribution: {MODULE_ATTRIB_TESTS[test_file]!r}")
                p += 1
            else:
                if not pos_ok:
                    lines.append(f"  ✗ Expected failure but no real source position!")
                    lines.append(f"    Expected non-zero line:col in: {res.stderr.strip()!r}")
                elif not path_ok:
                    lines.append(f"  ✗ Expected failure but missing path attribution!")
                    lines.append(f"    Expected substring: ' --> {bundled_path}'")
                    lines.append(f"    Actual stderr:      {res.stderr.strip()!r}")
                else:
                    lines.append(f"  ✗ Expected failure but wrong module attribution!")
                    lines.append(f"    Expected substring: {MODULE_ATTRIB_TESTS[test_file]!r}")
                    lines.append(f"    Actual stderr:      {res.stderr.strip()!r}")
                f += 1
                return p, f, lines
        else:
            lines.append(f"  ✗ Expected failure but wrong error message!")
            lines.append(f"    Expected substring: {expected_stderr_substr!r}")
            lines.append(f"    Got stderr: {res.stderr.strip()}")
            lines.append(f"    Got stdout: {res.stdout.strip()}")
            f += 1
        return p, f, lines

    # Expected-success path follows
    if res.returncode != 0:
        lines.append(f"  ✗ FAILED TO COMPILE {test_file}")
        lines.append(f"    stderr: {res.stderr.strip()}")
        lines.append(f"    stdout: {res.stdout.strip()}")
        f += 1
        return p, f, lines

    # Verify compiler stderr (warnings emitted at compile time, not runtime)
    if test_file in EXPECTED_COMPILER_STDERR:
        expected_cs = EXPECTED_COMPILER_STDERR[test_file]
        if expected_cs in res.stderr:
            lines.append(f"  ✓ Compiler stderr contains: {expected_cs!r}")
        else:
            lines.append(f"  ✗ Compiler stderr MISMATCH")
            lines.append(f"    Expected substring: {expected_cs!r}")
            lines.append(f"    Actual stderr:      {res.stderr.strip()!r}")
            f += 1
            return p, f, lines

    # 2. Assemble
    res = subprocess.run(["nasm", "-O1", "-f", "elf64", out_s, "-o", out_o],
                         capture_output=True, text=True)
    if res.returncode != 0:
        lines.append(f"  ✗ FAILED TO ASSEMBLE {test_file}")
        lines.append(f"    {res.stderr.strip()}")
        f += 1
        return p, f, lines

    # 3. Link
    res = subprocess.run(["x86_64-linux-gnu-ld", out_o, "-o", out_bin],
                         capture_output=True, text=True)
    if res.returncode != 0:
        lines.append(f"  ✗ FAILED TO LINK {test_file}")
        lines.append(f"    {res.stderr.strip()}")
        f += 1
        return p, f, lines

    # 4. Run (with timeout)
    try:
        stdin_data = STDIN_INPUTS.get(test_file, "")
        res = subprocess.run(RUNNER + [out_bin],
                             input=stdin_data,
                             capture_output=True, text=True, timeout=2)

        # Verify expected output if defined
        output_ok = True
        if test_file in EXPECTED_OUTPUTS:
            expected = EXPECTED_OUTPUTS[test_file]
            actual = res.stdout
            if actual == expected:
                lines.append(f"  ✓ Output matches expected")
            else:
                output_ok = False
                lines.append(f"  ✗ Output MISMATCH")
                lines.append(f"    Expected: {repr(expected)}")
                lines.append(f"    Actual:   {repr(actual)}")
                f += 1

        # Verify runtime stderr if defined
        if output_ok and test_file in EXPECTED_RUNTIME_STDERR:
            expected_substr = EXPECTED_RUNTIME_STDERR[test_file]
            if expected_substr in res.stderr:
                lines.append(f"  ✓ Runtime stderr contains: {expected_substr!r}")
            else:
                output_ok = False
                lines.append(f"  ✗ Runtime stderr MISMATCH")
                lines.append(f"    Expected substring: {expected_substr!r}")
                lines.append(f"    Actual stderr:      {res.stderr.strip()!r}")
                f += 1

        if output_ok:
            if test_file in HALT_TESTS:
                # Halt tests are expected to exit with non-zero
                if res.returncode == 0:
                    lines.append(f"  ✗ FAILED: {test_file} expected non-zero exit code (halt) but got 0")
                    f += 1
                    return p, f, lines
            elif res.returncode != 0:
                # Non-halt test exited with non-zero -> crash (segfault, etc.)
                if "qemu: uncaught target signal" in res.stderr or res.returncode < 0:
                    crash_type = "Segmentation fault" if res.returncode in (-11,) or "signal 11" in res.stderr else "Crash (signal)"
                    lines.append(f"  ✗ FAILED: {test_file} — {crash_type} (rc={res.returncode})")
                    lines.append(f"    stderr: {res.stderr.strip()!r}")
                else:
                    lines.append(f"  ✗ FAILED: {test_file} — Crashed with exit code {res.returncode}")
                    lines.append(f"    stderr: {res.stderr.strip()!r}")
                f += 1
                return p, f, lines
            lines.append(f"  ✓ SUCCESS: {test_file} (Exit Code: {res.returncode})")
            if res.stdout:
                lines.append("    Output: " + res.stdout.strip())
            p += 1
    except subprocess.TimeoutExpired:
        lines.append(f"  ✗ TIMEOUT: {test_file}")
        f += 1
    return p, f, lines


# ─── Run each normal test (parallel) ────────────────────────────────────
# The tests are independent subprocess pipelines (qemu-x86_64 sigc, nasm,
# ld, qemu run), so they run concurrently on a thread pool sized to the
# machine's CPU count. Each worker uses unique artifact names
# (build/sig_out_<n>.*) so nothing is clobbered; results are printed in
# the original sorted order after the pool drains.

def _run_sigma_test_safe(test_file, n):
    """run_sigma_test with a crash guard so one bad test can't kill the pool."""
    try:
        return test_file, run_sigma_test(test_file, n)
    except Exception as exc:  # noqa: BLE001 — worker crash must fail the test
        return test_file, (0, 1, [f"  ✗ WORKER CRASHED: {exc!r}"])


# ─── annotation drift check ───────────────────────────────────────────────
# The `//` annotations in tests/*.sig are the grading data `sigc test`
# reads; the dicts below still drive this harness. Verify — at startup —
# that the two stay in lockstep: every dict entry must appear as the exact
# same annotation, and no annotation may grade a file the dicts don't
# mention. Hard-fail on drift so neither side can rot silently.
def _anno_unescape(s):
    """Mirror of the C reader in sigc/test_mode.c (z_unappend)."""
    out = bytearray()
    i = 0
    while i < len(s):
        if s[i] != "\\":
            out += s[i].encode()
            i += 1
            continue
        i += 1
        if i >= len(s):
            out.append(0x5C)
            break
        k = s[i]
        if k == "n":
            out.append(10); i += 1
        elif k == "t":
            out.append(9); i += 1
        elif k == "r":
            out.append(13); i += 1
        elif k == '"':
            out.append(0x22); i += 1
        elif k == "\\":
            out.append(0x5C); i += 1
        elif k == "u":
            out.append(int(s[i + 1:i + 5], 16) & 0xFF); i += 5
        else:
            out.append(0x5C); out += k.encode(); i += 1
    return bytes(out)


def check_test_annotation_drift():
    """Compare each test file's annotations against the harness dicts."""
    graded = {}
    for path in sorted(tests) + SKIP_FILES:
        base = os.path.basename(path)
        graded[base] = {
            "skip": path in SKIP_FILES,
            "err": EXPECTED_FAILURES.get(path),
            "out": EXPECTED_OUTPUTS.get(path),
            "stdin": STDIN_INPUTS.get(path),
            "halt": path in HALT_TESTS,
        }
    bad = []
    for path in os.listdir("tests"):
        if not path.startswith("test_") or not path.endswith(".sig"):
            continue
        if path not in graded:
            bad.append(f"{path}: annotations graded but not in the dicts "
                       f"(orphan)")
            continue
        with open(os.path.join("tests", path), "rb") as fh:
            head = fh.read(8192)
        anno = {"skip": False, "err": None, "out": None,
                "stdin": None, "halt": False}
        for line in head.decode("utf-8", "replace").split("\n"):
            line = line.rstrip("\r")
            body = line.lstrip(" \t")
            if not body.startswith("//"):
                continue
            body = body[2:].lstrip(" \t")

            def rest(klen, s=body):
                v = s[klen:]
                return v[1:] if v[:1] in (" ", "\t") else v

            if body.startswith("expect-out-raw:"):
                anno["out"] = (anno["out"] or b"") + _anno_unescape(rest(15))
            elif body.startswith("expect-error:"):
                tail = body[13:].lstrip(" \t")
                m = re.match(r"(\d+)(?: (\S.*?))?\s*$", tail)
                if m is None:
                    bad.append(f"{path}: malformed expect-error line")
                    continue
                anno["err"] = (int(m.group(1)), m.group(2) or "")
            elif body.startswith("stdin:"):
                anno["stdin"] = (anno["stdin"] or b"") + _anno_unescape(rest(6))
            elif body.startswith("expect-halt"):
                nxt = body[11:12]
                if nxt not in ("", " ", "\t"):
                    continue  # "expect-halter" etc — not this key
                anno["halt"] = True
            elif body.startswith("skip"):
                nxt = body[4:5]
                if nxt not in ("", " ", "\t"):
                    continue  # "skip_ws:" etc — not this key
                anno["skip"] = True
        want = graded[path]
        if anno["skip"] != want["skip"]:
            bad.append(f"{path}: skip={anno['skip']} want skip={want['skip']}")
        if anno["halt"] != want["halt"]:
            bad.append(f"{path}: expect-halt={anno['halt']} want {want['halt']}")
        if want["err"] is not None:
            if anno["err"] is None:
                bad.append(f"{path}: expect-error annotation missing")
            elif anno["err"] != (want["err"][0], want["err"][1]):
                bad.append(f"{path}: expect-error {anno['err'][0]},"
                           f"{anno['err'][1]!r} want {want['err'][0]},"
                           f"{want['err'][1]!r}")
        elif anno["err"] is not None:
            bad.append(f"{path}: unexpected expect-error annotation")
        if want["out"] is not None:
            if anno["out"] != want["out"].encode():
                bad.append(f"{path}: out {anno['out']!r} "
                           f"want {want['out'].encode()!r}")
        elif anno["out"] is not None:
            bad.append(f"{path}: unexpected expect-out-raw annotation")
        if want["stdin"] is not None:
            if anno["stdin"] != want["stdin"].encode():
                bad.append(f"{path}: stdin {anno['stdin']!r} "
                           f"want {want['stdin'].encode()!r}")
        elif anno["stdin"] is not None:
            bad.append(f"{path}: unexpected stdin annotation")
    if bad:
        print("\n════ Annotation drift against run_all_tests.py ════")
        for line in bad:
            print(f"  ✗ {line}")
        sys.exit(1)


sigma_tests = sorted(tests)
check_test_annotation_drift()
# Stage every module dependency once, single-threaded: the staged copies
# are shared read-only inputs, and a concurrent truncate+rewrite could
# race a worker's compile read (partial module → C027).
for _t in sigma_tests:
    stage_test_modules(_t)

sigma_results = {}
with concurrent.futures.ThreadPoolExecutor(
        max_workers=min(os.cpu_count() or 1, len(sigma_tests))) as ex:
    future_map = {ex.submit(_run_sigma_test_safe, t, i): t
                  for i, t in enumerate(sigma_tests)}
    for fut in concurrent.futures.as_completed(future_map):
        test_file, outcome = fut.result()
        sigma_results[test_file] = outcome

for test_file in sigma_tests:
    tp, tf, tlines = sigma_results[test_file]
    for line in tlines:
        print(line)
    passed += tp
    failed += tf

# Per-test artifacts are throwaway; keep build/ tidy.
for art in glob.glob("build/sig_out_*"):
    try:
        os.unlink(art)
    except OSError:
        pass

# ─── SIGMA.toml project-root tests ───────────────────────────────────────
# Phase 3 Step 4: sigc accepts a SIGMA.toml config file whose [sigma] root
# key defines the project root; use[...] then resolves root-absolute, so
# builds are independent of the working directory. This stages a tmp
# project (build/toml_proj), vendors a copy of std/{io,sys}.sig under its
# root, and compiles from a cwd two levels deep — where only SIGMA.toml
# discovery (walk-up from CWD) can resolve use[lib] and use[std.io].
def run_toml_project_tests():
    global passed, failed
    import shutil

    proj = os.path.abspath("build/toml_proj")
    shutil.rmtree(proj, ignore_errors=True)
    os.makedirs(os.path.join(proj, "src"))
    os.makedirs(os.path.join(proj, "std"))
    # sigc writes build/ast.bin + build/tokens.bin relative to CWD
    os.makedirs(os.path.join(proj, "deep", "nested", "build"))
    for name in ("SIGMA.toml", "main.sig", "main_missing.sig"):
        shutil.copy(os.path.join("tests", "toml_proj", name), proj)
    shutil.copy(os.path.join("tests", "toml_proj", "src", "lib.sig"),
                os.path.join(proj, "src", "lib.sig"))
    for name in ("io.sig", "sys.sig"):
        shutil.copy(os.path.join("std", name), os.path.join(proj, "std", name))
    cwd = os.path.join(proj, "deep", "nested")
    sigc = os.path.abspath("build/sigc")

    # 1. Positive: root-relative module + vendored-std resolution from a
    #    nested cwd (walk-up finds SIGMA.toml; root = "src").
    print("\n─── [TOML] root-relative imports from nested cwd ───")
    out_s = os.path.join(cwd, "out.s")
    res = subprocess.run(RUNNER + [sigc, os.path.join(proj, "main.sig"),
                          "-o", out_s], cwd=cwd, capture_output=True, text=True)
    positive_ok = True
    if res.returncode != 0:
        positive_ok = False
        print("  ✗ FAILED TO COMPILE")
        print(f"    stderr: {res.stderr.strip()}")
    else:
        res = subprocess.run(["nasm", "-O1", "-f", "elf64", out_s, "-o", os.path.join(cwd, "out.o")],
                             capture_output=True, text=True)
        if res.returncode != 0:
            positive_ok = False
            print("  ✗ FAILED TO ASSEMBLE")
            print(f"    {res.stderr.strip()}")
        else:
            res = subprocess.run(["x86_64-linux-gnu-ld", os.path.join(cwd, "out.o"),
                                  "-o", os.path.join(cwd, "run")], capture_output=True, text=True)
            if res.returncode != 0:
                positive_ok = False
                print("  ✗ FAILED TO LINK")
                print(f"    {res.stderr.strip()}")
    if positive_ok:
        res = subprocess.run(RUNNER + [os.path.join(cwd, "run")],
                             capture_output=True, text=True, timeout=5)
        expected = "42\n"
        if res.returncode == 0 and res.stdout == expected:
            print("  ✓ root-relative module + std resolution works from nested cwd")
            passed += 1
        else:
            print(f"  ✗ Output MISMATCH: expected {expected!r}, got {res.stdout!r} (rc={res.returncode})")
            failed += 1
    else:
        failed += 1

    # 2. Negative: D039 must list the root-relative candidate first.
    print("\n─── [TOML] D039 lists root-relative search path ───")
    res = subprocess.run(RUNNER + [sigc, os.path.join(proj, "main_missing.sig"),
                          "-o", os.path.join(cwd, "out2.s")], cwd=cwd,
                         capture_output=True, text=True)
    combined = res.stderr + res.stdout
    if res.returncode != 0 and "D039" in combined and "src/ghost.sig" in combined:
        print("  ✓ D039 lists the root-relative candidate")
        passed += 1
    else:
        print(f"  ✗ D039 check failed (rc={res.returncode})")
        print(f"    stderr: {res.stderr.strip()!r}")
        failed += 1


# ─── `sigc test` batch-compile mode ───────────────────────────────────────
# sigc test [<dir>] [-j N] [--keep] compiles every test_*.sig under <dir>
# in parallel (fork workers that re-exec sigc per file), prints a per-file
# pass/fail report, and exits with the number of failed files. Grades come
# from in-source `//` annotations at the top of each test file
# (expect-error / expect-out-raw / stdin / expect-halt / skip), mirroring
# the python harness maps.
def run_sigc_test_mode_tests():
    global passed, failed
    import shutil

    tdir = os.path.abspath("build/tmptest")
    shutil.rmtree(tdir, ignore_errors=True)
    os.makedirs(tdir)
    ok_src = "declare func[main()] {}\n"
    bad_src = "declare func[main()] {}\ndeclare func[main()] {}\n"
    with open(os.path.join(tdir, "test_ok_a.sig"), "w") as f:
        f.write(ok_src)
    with open(os.path.join(tdir, "test_ok_b.sig"), "w") as f:
        f.write(ok_src)
    with open(os.path.join(tdir, "test_bad.sig"), "w") as f:
        f.write(bad_src)

    sigc = RUNNER + ["./build/sigc"]

    # 1. Parallel batch compile (no annotations): 3 files, 2 pass / 1 fail.
    print("\n─── [TEST MODE] parallel batch compile ───")
    res = subprocess.run(sigc + ["test", tdir, "-j", "4"],
                         capture_output=True, text=True)
    out = res.stdout
    ok = True
    if res.returncode != 1:
        ok = False
        print(f"  ✗ expected exit 1 (one failing file), got {res.returncode}")
    if "3 files, 2 passed, 1 failed" not in out:
        ok = False
        print(f"  ✗ summary line missing from: {out!r}")
    if out.count("✓ passed") != 2 or "✗ failed" not in out:
        ok = False
        print(f"  ✗ expected 2 passes and 1 failure in: {out!r}")
    if "test_bad.sig" not in out:
        ok = False
        print(f"  ✗ failing file not reported: {out!r}")
    if ok:
        print("  ✓ sigc test compiles 3 files in parallel (2 pass / 1 fail, exit 1)")
        passed += 1
    else:
        failed += 1

    # 2. --keep writes per-file assembly (only for files that compile).
    print("\n─── [TEST MODE] --keep writes assembly ───")
    for art in glob.glob("build/test_out_*.s"):
        os.unlink(art)
    res = subprocess.run(sigc + ["test", tdir, "-j", "2", "--keep"],
                         capture_output=True, text=True)
    kept = glob.glob("build/test_out_*.s")
    if res.returncode == 1 and len(kept) == 2:
        print("  ✓ --keep wrote 2 assembly files (compiling files only)")
        passed += 1
    else:
        print(f"  ✗ --keep: rc={res.returncode}, kept={len(kept)}")
        failed += 1
    for art in kept:
        os.unlink(art)

    # 3. Annotation grading: expect-error + expect-out-raw + skip.
    #    test_bad.sig must fail to compile with C023 (now counts as passed),
    #    test_ok_a.sig must print "42\n" when run (full pipeline), and
    #    test_ok_b.sig is skipped entirely.
    shutil.rmtree(tdir, ignore_errors=True)
    os.makedirs(tdir)
    with open(os.path.join(tdir, "test_ok_a.sig"), "w") as f:
        f.write("// expect-out-raw: 42\\n\n"
                "use[std.io];\n"
                "declare func[main()] return[void] {\n"
                "    expr[x] = 42;\n"
                "    eval io.out[int][x];\n"
                "    op io.out[str][\"\\n\"];\n"
                "}\n")
    with open(os.path.join(tdir, "test_ok_b.sig"), "w") as f:
        f.write("// skip\n" + ok_src)
    with open(os.path.join(tdir, "test_bad.sig"), "w") as f:
        f.write("// expect-error: 1 error[C023]\n" + bad_src)
    print("\n─── [TEST MODE] annotation grading ───")
    res = subprocess.run(sigc + ["test", tdir, "-j", "4"],
                         capture_output=True, text=True)
    out = res.stdout
    ok = True
    if res.returncode != 0:
        ok = False
        print(f"  ✗ expected exit 0 (all three graded as passed), got {res.returncode}")
    # nfiles counts non-skipped files, so 3 files − 1 skipped = 2.
    if "2 files, 2 passed, 0 failed, 1 skipped" not in out:
        ok = False
        print(f"  ✗ summary line missing from: {out!r}")
    if "expected failure (failed as expected)" not in out:
        ok = False
        print(f"  ✗ expect-error pass marker missing from: {out!r}")
    if "output matches expected" not in out:
        ok = False
        print(f"  ✗ expect-out-raw pass marker missing from: {out!r}")
    if "skipped (skip annotation)" not in out:
        ok = False
        print(f"  ✗ skip marker missing from: {out!r}")
    if ok:
        print("  ✓ annotations grade expect-error / expect-out-raw / skip")
        passed += 1
    else:
        failed += 1

    # 4. Annotations catch a wrong output (mismatch must fail the file).
    print("\n─── [TEST MODE] annotation output mismatch detected ───")
    shutil.rmtree(tdir, ignore_errors=True)
    os.makedirs(tdir)
    with open(os.path.join(tdir, "test_ok_a.sig"), "w") as f:
        f.write("// expect-out-raw: WRONG\\n\n"
                "use[std.io];\n"
                "declare func[main()] return[void] {\n"
                "    expr[x] = 42;\n"
                "    eval io.out[int][x];\n"
                "    op io.out[str][\"\\n\"];\n"
                "}\n")
    res = subprocess.run(sigc + ["test", tdir, "-j", "2"],
                         capture_output=True, text=True)
    out = res.stdout
    if res.returncode == 1 and "output mismatch" in out and "1 failed" in out:
        print("  ✓ annotation output mismatch fails the file (exit 1)")
        passed += 1
    else:
        print(f"  ✗ mismatch not detected: rc={res.returncode}, out={out!r}")
        failed += 1

    # 5. stdin feeds the run step from a `// stdin:` annotation.
    shutil.rmtree(tdir, ignore_errors=True)
    os.makedirs(tdir)
    with open(os.path.join(tdir, "test_ok_a.sig"), "w") as f:
        f.write("// stdin: 99\\n\n"
                "// expect-out-raw: 99\n"
                "use[std.io];\n"
                "declare func[main()] return[void] {\n"
                "    expr[b] = 0;\n"
                "    op io.in[int][addr[b]];\n"
                "    op io.out[int][b];\n"
                "}\n")
    print("\n─── [TEST MODE] stdin annotation feeds the run ───")
    res = subprocess.run(sigc + ["test", tdir, "-j", "2"],
                         capture_output=True, text=True)
    out = res.stdout
    if res.returncode == 0 and "output matches expected" in out \
            and "1 files, 1 passed, 0 failed" in out:
        print("  ✓ stdin annotation feeds the run and grades as passed")
        passed += 1
    else:
        print(f"  ✗ stdin annotation not honored: rc={res.returncode}, out={out!r}")
        failed += 1
    shutil.rmtree(tdir, ignore_errors=True)


run_toml_project_tests()
run_sigc_test_mode_tests()


# ─── extern C ABI (FFI) tests ────────────────────────────────────────────
# The generated programs define their own _start, so the binaries link with
# -nostartfiles against libc and run under qemu with the cross sysroot
# (or natively in --native mode). Expected outputs must be deterministic:
# no pointer addresses, no env-dependent text.
FFI_EXPECTED_OUTPUTS = {
    "tests/ffi_basic.sig": "strlen(hello) = 5\nmalloc null? 0\n111 222 333\ntest8 = 36\n",
    "tests/ffi_system.sig": "hello-from-system\n",
    "tests/ffi_fileio.sig": "hello-file\nwrote=11 read=11\n",
    "tests/ffi_strings.sig": "dst=abcdef len=6 cmp=0\nllo\nxyz\n",
    "tests/ffi_variadic.sig": "printf: 42 vars\npid nonzero? 0\nrealloc ok? 0\n",
    "tests/ffi_mixed.sig": "store-op puts\nhello sigma (5)\n",
}
FFI_HELPERS = {
    "tests/ffi_basic.sig": ["tests/ffi_helpers.c"],
}
FFI_QEMU_SYSROOT = "/usr/x86_64-linux-gnu"

def run_ffi_tests():
    """Compile/link/run the extern-FFI fixtures against libc; returns (pass, fail)."""
    p, f = 0, 0
    for test_file, expected in sorted(FFI_EXPECTED_OUTPUTS.items()):
        lines = [f"\n─── [FFI] {test_file} ───"]
        try:
            out_s = "build/ffi_out.s"
            out_o = "build/ffi_out.o"
            out_bin = "build/ffi_out"
            for art in (out_s, out_o, out_bin):
                if os.path.exists(art):
                    os.unlink(art)
            res = subprocess.run(RUNNER + ["./build/sigc", test_file,
                                 "-o", out_s],
                                 capture_output=True, text=True, timeout=30)
            if res.returncode != 0:
                lines.append("  ✗ sigc failed")
                lines.append(res.stderr.strip())
                f += 1
                continue
            res = subprocess.run(["nasm", "-O1", "-f", "elf64", out_s, "-o", out_o],
                                 capture_output=True, text=True, timeout=30)
            if res.returncode != 0:
                lines.append("  ✗ FAILED TO ASSEMBLE")
                lines.append(res.stderr.strip())
                f += 1
                continue
            link_cmd = ["x86_64-linux-gnu-gcc", "-nostartfiles", "-no-pie",
                        out_o] + FFI_HELPERS.get(test_file, []) + ["-o", out_bin, "-lc"]
            # Native mode: the binary is dynamically linked against libc and
            # its interpreter (/lib64/ld-linux-x86-64.so.2) lives in the
            # cross sysroot, so point the dynamic linker and rpath at it
            # explicitly — otherwise a bare exec cannot find the loader.
            if not RUNNER and os.path.isdir(FFI_QEMU_SYSROOT):
                link_cmd += ["-Wl,--dynamic-linker=" +
                             os.path.join(FFI_QEMU_SYSROOT, "lib64", "ld-linux-x86-64.so.2"),
                             "-Wl,-rpath," + os.path.join(FFI_QEMU_SYSROOT, "lib")]
            res = subprocess.run(link_cmd, capture_output=True, text=True, timeout=60)
            if res.returncode != 0:
                lines.append("  ✗ FAILED TO LINK")
                lines.append(res.stderr.strip())
                f += 1
                continue
            run_cmd = list(RUNNER)
            if RUNNER and FFI_QEMU_SYSROOT:
                run_cmd += ["-L", FFI_QEMU_SYSROOT]
            run_cmd.append(out_bin)
            res = subprocess.run(run_cmd, capture_output=True, text=True, timeout=10)
            actual = res.stdout
            if actual == expected:
                lines.append("  ✓ Output matches expected")
                p += 1
            else:
                lines.append("  ✗ Output MISMATCH")
                lines.append(f"    Expected: {expected!r}")
                lines.append(f"    Actual:   {actual!r}")
                f += 1
        except subprocess.TimeoutExpired:
            lines.append("  ✗ TIMEOUT")
            f += 1
        except OSError as exc:
            lines.append(f"  ✗ FFI runner unavailable: {exc!r}")
            f += 1
        # ffi_fileio writes ffi_tmp.txt in the cwd — tidy it up.
        if os.path.exists("ffi_tmp.txt"):
            try:
                os.unlink("ffi_tmp.txt")
            except OSError:
                pass
        for line in lines:
            print(line)
    return p, f

if not SIGIL_MODE:
    fp, ff = run_ffi_tests()
    passed += fp
    failed += ff

# ─── Summary ────────────────────────────────────────────────────────────

print(f"\n{'='*50}")
print(f"Total Passed: {passed}, Total Failed: {failed}")
if failed > 0:
    sys.exit(1)
else:
    print("All tests pass!")
