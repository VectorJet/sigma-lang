/*
 * core/defs.sig — the constants every frontend module shares.
 *
 * tools/compiler-tools/feprep.sig (build.sig, and tools/compiler-tools/sigc0.sh) prepends
 * these definitions to each module before compiling it, so a constant is written once
 * here and read everywhere. Each module imports the ones it reads with
 * `use[... from defs]`.
 *
 * Node kinds (N_*) and each feature's keywords (KW_*) are in core/syntax.sig, one
 * section per feature; features/<feature>/ast.sig has the accessors for that
 * feature's node kinds. This file holds only what all of them share: the token
 * record and kinds, the node record and flags, the type and symbol records, and
 * the flags and annotations more than one feature reads.
 */

/*
 * ── System calls ────────────────────────────────────────────────────────
 * fe_syscall / rt_sys5 take the x86_64 Linux numbers; core/rt maps each one
 * to the running machine's call.
 */
public const SYS_READ: i64              = 0;
public const SYS_WRITE: i64             = 1;
public const SYS_OPEN: i64              = 2;
public const SYS_CLOSE: i64             = 3;
public const SYS_STAT: i64              = 4;
public const SYS_LSTAT: i64             = 6;
public const SYS_IOCTL: i64             = 16;
public const SYS_ACCESS: i64            = 21;
public const SYS_SCHED_YIELD: i64       = 24;
public const SYS_DUP2: i64              = 33;
public const SYS_NANOSLEEP: i64         = 35;
public const SYS_ALARM: i64             = 37;
public const SYS_GETPID: i64            = 39;
public const SYS_FORK: i64              = 57;
public const SYS_EXECVE: i64            = 59;
public const SYS_EXIT: i64              = 60;
public const SYS_WAIT4: i64             = 61;
public const SYS_KILL: i64              = 62;
public const SYS_FLOCK: i64             = 73;
public const SYS_GETCWD: i64            = 79;
public const SYS_CHDIR: i64             = 80;
public const SYS_RENAME: i64            = 82;
public const SYS_MKDIR: i64             = 83;
public const SYS_RMDIR: i64             = 84;
public const SYS_UNLINK: i64            = 87;
public const SYS_SYMLINK: i64           = 88;
public const SYS_READLINK: i64          = 89;
public const SYS_GETPPID: i64           = 110;
public const SYS_PRCTL: i64             = 157;
public const SYS_SCHED_GETAFFINITY: i64 = 204;
public const SYS_GETDENTS64: i64        = 217;
public const SYS_GETRUSAGE: i64         = 98;
public const SYS_PPOLL: i64             = 271;
public const SYS_PIPE2: i64             = 293;
public const SYS_CLOCK_GETTIME: i64     = 228;
public const SYS_OPENAT: i64            = 257;
public const SYS_UNLINKAT: i64          = 263;
public const SYS_UTIMENSAT: i64         = 280;

// open flags and directory entry kinds, in the same x86_64 numbering
public const O_DIRECTORY: i64  = 65536;
public const O_NOFOLLOW: i64   = 131072;
public const AT_REMOVEDIR: i64 = 512;
public const DT_UNKNOWN: i64   = 0;
public const DT_DIR: i64       = 4;
public const DT_REG: i64       = 8;
public const DT_LNK: i64       = 10;
public const DIR_MODE: i64     = 493; // 0755: a directory the compiler makes

// the category of code a generator makes (book 22.8)
public const CODE_EXPR: i64     = 1; // an expression
public const CODE_DECLS: i64    = 2; // declarations
public const CODE_STMTS: i64    = 3; // statements
public const CODE_INPLACE: i64  = 4; // @syntax[x] returned: x itself was changed
public const CODE_FIELD_OF: i64 = 5; // one field of a store declaration (@fields)
public const CODE_PARSER: i64   = 6; // a procedural form's token stream (parser object)
public const CODE_FIELD: i64    = 7; // a store field made by @field[name, T]

// what a substitution (core/records) puts in place of a name
public const SUB_NAME: i64  = 1; // another name
public const SUB_STR: i64   = 2; // a string
public const SUB_CODE: i64  = 3; // code
public const SUB_VALUE: i64 = 4; // a compile-time value, as a literal

/*
 * ── Token record (16 bytes, core/records.sig token) ─────────────────────
 *   +0  kind (T_* or KW_BASE + keyword id), i16
 *   +2  its text record (core/records tok_rec_add), u16; 0: synthesized
 *   +4  length of its text in bytes, i32
 *   +8  symbol id (identifiers and keywords), i32
 *   +12 its byte offset in the record's text, i32 (text and position both
 *       come from it: tok_txt, lexer tok_pos); with record 0, its entry in
 *       the synthesized texts (tok_synth_add)
 */
public const TOK_SIZE: i64 = 16;

// ── Token kinds ─────────────────────────────────────────────────────────
public const T_EOF: i64      = 1;
public const T_IDENT: i64    = 2;
public const T_INT: i64      = 3;  // decimal / 0x / 0b, '_' separators
public const T_FLOAT: i64    = 4;
public const T_STR: i64      = 5;  // "..." and """...""" (escapes decoded later)
public const T_RSTR: i64     = 6;  // r"..." and r"""...""" (no escapes)
public const T_CSTR: i64     = 12; // c"..." (a cstr: NUL-terminated, escapes decoded, book 4.6)
public const T_FSTR: i64     = 11; // f"..." (lexer-internal: expanded to its print list, book 4.6.1)
public const T_CHAR: i64     = 7;  // 'c'  (char, a u32 scalar)
public const T_BYTE: i64     = 8;  // b'c' (u8)
public const T_RAWBLOCK: i64 = 9;  // the body of @asm { ... } / @sigil { ... }
public const T_ATNAME: i64   = 10; // @name: intrinsics and hooks (@embedFile, @before)

public const T_LPAREN: i64   = 20;
public const T_RPAREN: i64   = 21;
public const T_LBRACK: i64   = 22;
public const T_RBRACK: i64   = 23;
public const T_LBRACE: i64   = 24;
public const T_RBRACE: i64   = 25;
public const T_COMMA: i64    = 26;
public const T_SEMI: i64     = 27;
public const T_COLON: i64    = 28;
public const T_DCOLON: i64   = 29; // :: module paths (book 18.5.1)
public const T_DOT: i64      = 30;
public const T_DOTDOT: i64   = 31;
public const T_EQ: i64       = 32; // =
public const T_FATARROW: i64 = 33; // =>
public const T_ARROW: i64    = 34; // ->
public const T_QUESTION: i64 = 35;
public const T_HASH: i64     = 36;
public const T_AT: i64       = 37;

// operators (compound assignment form = operator + T_ASSIGN_OFS)
public const T_PLUS: i64       = 40;
public const T_MINUS: i64      = 41;
public const T_STAR: i64       = 42;
public const T_SLASH: i64      = 43;
public const T_PERCENT: i64    = 44;
public const T_CARET: i64      = 45; // ^  exponentiation
public const T_STARSTAR: i64   = 46; // ** array repeat
public const T_PLUSPLUS: i64   = 47; // ++ concatenation
public const T_SHL: i64        = 48;
public const T_SHR: i64        = 49;
public const T_ROTL: i64       = 50; // <<|
public const T_ROTR: i64       = 51; // >>|
public const T_LT: i64         = 52;
public const T_GT: i64         = 53;
public const T_LE: i64         = 54;
public const T_GE: i64         = 55;
public const T_EQEQ: i64       = 56;
public const T_NE: i64         = 57;
public const T_AMP: i64        = 58;
public const T_XOR: i64        = 59; // ^^ bitwise xor
public const T_PIPE: i64       = 60;
public const T_ANDAND: i64     = 61;
public const T_OROR: i64       = 62;
public const T_BANG: i64       = 63;
public const T_TILDE: i64      = 64;
public const T_PLUSW: i64      = 65;  // +% wrapping
public const T_MINUSW: i64     = 66;  // -%
public const T_STARW: i64      = 67;  // *%
public const T_PLUSS: i64      = 68;  // +| saturating
public const T_MINUSS: i64     = 69;  // -|
public const T_STARS: i64      = 70;  // *|
public const T_ASSIGN_OFS: i64 = 100; // T_PLUS + 100 is +=, and so on

// ── Keywords (Appendix B) ───────────────────────────────────────────────
// A keyword's kind is KW_BASE + its id. Each feature defines its own KW_* in its
// token.sig; the ids fit inside [KW_BASE, KW_LAST].
public const KW_BASE: i64 = 200;
public const KW_LAST: i64 = 298;

// ── Diagnostics ─────────────────────────────────────────────────────────
// Zork reports wrap at this column (zork/render, zork/zork)
public const ZORK_WIDTH: i64 = 80;

// phases (the [Zork][Phase] banner, book 23.12): Zork's protocol phase ids,
// sigma/zork/zork.sig (which adds 7 Runtime and 8 Link)
public const PH_LEXER: i64    = 1;
public const PH_PARSE: i64    = 2;
public const PH_SEMANTIC: i64 = 3;
public const PH_CODEGEN: i64  = 4;
public const PH_DRIVER: i64   = 5;
public const PH_WARNING: i64  = 6;

/*
 * ── AST node record (112 bytes) ─────────────────────────────────────────
 *   +0   kind (N_* in the feature token.sig files)
 *   +8   pos (line << 24 | column, both 1-based)
 *   +16  source id
 *   +24  a  +32 b  +40 c  +48 d  +56 e  +64 f  (kind-specific, see ast.sig)
 *   +72  next (sibling in a list)
 *   +80  ty (set by the semantic pass)
 *   +88  flags (F_*)
 *   +96  sym (a declaration's symbol, set by the semantic pass)
 *   +104 ext  the node's extension record, 0 for most nodes (core/node.sig
 *          node_ext): the fields only declarations and injected nodes have,
 *          kept apart so every other node is 56 bytes smaller:
 *          toks toki tokn  a declaration's token array, its keyword token's
 *                          index and its token count (to re-parse generics)
 *          con             a function's contract clauses (an N_ATTR list)
 *          spant span0 span1  a top-level item's token array, its first token
 *                          (modifiers included), one past its last (book 18.12)
 *          prov            an injected node's provenance record (a generator,
 *                          a comptime block, derive)
 */
public const NODE_SIZE: i64 = 112;
public const NK: i64        = 0;
public const NPOS: i64      = 8;
public const NSRC: i64      = 16;
public const NA: i64        = 24;
public const NB: i64        = 32;
public const NC: i64        = 40;
public const ND: i64        = 48;
public const NE: i64        = 56;
public const NF: i64        = 64;
public const NNEXT: i64     = 72;
public const NTY: i64       = 80;
public const NFLAGS: i64    = 88;
public const NSYM: i64      = 96;
public const NX: i64        = 104;

/*
 * ── Provenance record (40 bytes, infrastructure/context/inject) ─────────
 *   +0 who (C string: "generator 'mk'")  +8 phase (PH_*)
 *   +16 source id and +24 position of the site that asked for the injection
 *   +32 the site's own provenance (0: the site is source code)
 */
public const PROV_SIZE: i64   = 40;
public const PROV_WHO: i64    = 0;
public const PROV_PHASE: i64  = 8;
public const PROV_SRC: i64    = 16;
public const PROV_POS: i64    = 24;
public const PROV_PARENT: i64 = 32;

/*
 * ── Node flags ──────────────────────────────────────────────────────────
 * A flag means something only on the node kinds that define it, so a bit may be
 * used twice for different kinds: F_RAW marks a raw place and F_PATH a '::'
 * path, and a node is only ever one kind.
 */
public const F_MUT: i64          = 1;
public const F_PUBLIC: i64       = 2;
public const F_PRIVATE: i64      = 4;
public const F_EXPORT: i64       = 8;
public const F_PURE: i64         = 16;
public const F_LOCAL_USE: i64    = 16; // on N_USE: a use statement inside a block (book 18.5.7)
public const F_ISOLATED: i64     = 32;
public const F_UNSAFE: i64       = 64;
public const F_NOSEMI: i64       = 128;
public const F_PAREN: i64        = 256;
public const F_RAW: i64          = 512;  // a raw place: an lvalue taken without evaluation
public const F_PATH: i64         = 512;  // N_MEMBER written with '::' (book 18.5.1)
public const F_CSTR: i64         = 1024; // on N_STR: a c"..." literal, always a cstr
public const F_REVERSE: i64      = 1024;
public const F_ERR: i64          = 2048;
public const F_READONLY: i64     = 4096;
public const F_COMPTIME: i64     = 8192;
public const F_FOREIGN: i64      = 16384;
public const F_OWN: i64          = 32768;
public const F_RAWBODY: i64      = 65536;        // a function whose body is @sigil / @asm
public const F_VARIADIC: i64     = 131072;       // a foreign function taking `...`
public const F_UNSAFE_FFI: i64   = 262144;       // #[unsafe_ffi]: foreign calls were verified (book 26.9)
public const F_CONTRACT_OFF: i64 = 524288;       // unsafe contract_off (book 17.4)
public const F_MACRO: i64        = 1048576;      // comptime func returning expr: spliced, never run
public const F_UNTIL: i64        = 2097152;      // over[i = a until b]: b excluded
public const F_NOALIAS: i64      = 2097152;      // `noalias func` returning a pointer: each result is a fresh object, reached through no other pointer (book 29.4.5)
public const F_PRED: i64         = 4194304;      // pred / predicate: a pure bool function usable as a refinement
public const F_IFACE: i64        = 8388608;      // an interface (book 17.13): a constraint whose ops carry contracts
public const F_EFFECT: i64       = 16777216;     // effect[...] on a function: its declared effect set; on N_CONSTRAINT: an effect declaration (book 17.9.4)
public const F_CALLEE: i64       = 33554432;     // on an expression: what a call calls, so not a function used as a value (F_STACKENV is on closures only)
public const F_ABORT: i64        = 2048;         // on N_OPDECL: `abort op` of an effect, whose handler may leave (book 17.9.5)
public const F_STACKENV: i64     = 33554432;     // N_CLOSURE passed straight to a noescape parameter: its environment lives in the caller's frame (book 31.1.1)
public const F_ZORK: i64         = 33554432;     // zork handler Name { op handle[...] } (book 23.9)
public const F_NOCHECK: i64      = 67108864;     // an index proven in bounds: no runtime check (book 6.10, 27.5.1)
public const F_UNCHECKED: i64    = 134217728;    // #[unchecked]: the function's bounds checks are removed (book 27.5.1)
public const F_INTERNC: i64      = 268435456;    // a function an internc block defines (book 26.4.1): C ABI, no libc
public const F_PACKED: i64       = 536870912;    // #[packed] / store[packed]: no field padding (book 26.5)
public const F_UNION: i64        = 1073741824;   // store[union]: every field at offset 0 (a C union, book 26.4.3)
public const F_INTERNAL: i64     = 2147483648;   // `internal` visibility: the declaring package only (book 18.7)
public const F_C_ENUM: i64       = 4294967296;
public const F_TRACK_CALLER: i64 = 8589934592;   // #[track_caller]: its panics report the caller's location (book 23.9) // #[c_enum]: imported C enumerators may alias one discriminant
public const F_PLACEHOLDER: i64  = 34359738368;  // @placeholder func ...;: a body an on[checked] listener supplies (book 22.16)
public const F_UNSAFE_SEEN: i64  = 68719476736;  // an @unsafe { } block sema checked
public const F_UNSAFE_USED: i64  = 137438953472; // ... and something in it needed unsafe (nit needless-unsafe)
public const F_QUOTE: i64        = 17179869184;  // an @ast { ... } block: quoted code, a code value (book 22.4)

// ── Resource profiles (book 17.9.3): @profile[...] on a function ────────
// A profile is a set of PROF_* bits; on N_FUNC / N_OPDECL the bits sit at
// PROF_SHIFT in the flags, once func_signature has resolved the names.
public const PROF_NO_ALLOC: i64      = 1;  // no heap allocation
public const PROF_NO_PANIC: i64      = 2;  // no trap, check or panic path
public const PROF_NO_RECURSION: i64  = 4;  // in no call cycle
public const PROF_BOUNDED_STACK: i64 = 8;  // no recursion, no indirect call: a static stack bound
public const PROF_CONSTANT_TIME: i64 = 16; // no secret-dependent branch, index or variable-time op
public const PROF_ALL: i64           = 31;
public const PROF_SHIFT: i64         = 38;
public const F_PROFILED: i64         = 8796093022208; // 2^43 on N_FUNC: profile names resolved
public const F_PROFILE_DECL: i64     = 8796093022208; // 2^43 on N_CONST: `profile name = [...]`

// ── Build options (-Z / -C), opt_set / opt_on in rt ─────────────────────
public const OPT_CONTRACT_OFF: i64   = 1;   // -Z contract-off: no contract checks (book 17.4)
public const OPT_REPORT_CHECKS: i64  = 2;   // -Z report-checks: W031 / W037 for inserted checks
public const OPT_DENY_UNCHECKED: i64 = 4;   // -Z deny-unchecked: an unprovable check is S084
public const OPT_NO_BOUNDS: i64      = 8;   // -C bounds-check=off (book 27.5.1)
public const OPT_UNSAFE_PTRS: i64    = 16;  // -C unsafe-pointers: the pointer capabilities everywhere (book 5.15)
public const OPT_UNSAFE_UNION: i64   = 32;  // -C unsafe-union-cast: union as without R003 (book 5.15)
public const OPT_LIBRARY: i64        = 64;  // --library: no main is expected (a build.sig library target)
public const OPT_NO_TRACES: i64      = 256; // -Z zork-traces=off: no return traces (book 23.5.1)
public const OPT_INTERNALS: i64      = 128; // -C internals: `internal` members of other packages are visible (book 18.7)

// ── Raw bodies: what the parser reads as unlexed text after a token ─────
public const RAW_ASM: i64   = 1; // @asm { ... }
public const RAW_SIGIL: i64 = 2; // @sigil { ... }
public const RAW_C: i64     = 3; // internc { ... }
public const RAW_DECL: i64  = 4; // @decl { English } (book 23.22)

// ── Toolchain-context questions (infrastructure/context/ask: ctx_ask) ───
// The hundreds digit names the part of the toolchain that answers; it answers
// when asked, whether or not it has run yet. -1 (CTX_NO_ANSWER) when it can't.
public const CTX_NO_ANSWER: i64       = -1;
public const Q_LEX_KEYWORD: i64       = 101; // (p, n): the keyword kind of the word, or 0
public const Q_PARSE_RAW_BODY: i64    = 201; // (token kind, p, n): RAW_* the parser reads after it, or 0
public const Q_LOWER_SYMBOL: i64      = 301; // (function node, owner): the symbol codegen gives it (C string)
public const Q_BACKEND_PTR_BYTES: i64 = 401; // sigil: pointer width on the target
public const Q_BACKEND_GPRS: i64      = 402; // sigil: allocatable general-purpose registers
public const Q_BACKEND_FPRS: i64      = 403; // sigil: floating-point registers
public const Q_BACKEND_CSEL: i64      = 404; // sigil: 1 if the target has a conditional select
public const Q_C_INT_BYTES: i64       = 501; // sigcc: sizeof(int)
public const Q_C_LONG_BYTES: i64      = 502; // sigcc: sizeof(long)
public const Q_C_PTR_BYTES: i64       = 503; // sigcc: sizeof(void *)
public const Q_C_CHAR_SIGNED: i64     = 504; // sigcc: 1 if plain char is signed
// 6xx sigld, from the previous link of this output (a prediction: the next
// link checks it, and the driver compiles again without it if that fails)
public const Q_LINK_IMAGE_BYTES: i64   = 601; // bytes the loaded image spanned
public const Q_LINK_SYMBOL_OFFSET: i64 = 602; // (symbol): its address - the image start
public const Q_LINK_REFERENCED: i64    = 603; // (symbol): inputs other than its own that used it

// ── Targets (infrastructure/context: ctx_target) ───────────────────────
public const TGT_AMD64: i64 = 1; // x86_64; also what no --target means
public const TGT_ARM64: i64 = 2; // aarch64
public const TGT_RV64: i64  = 3; // riscv64
public const TGT_ARM32: i64 = 4; // 32-bit ARM (GBA): 4-byte pointers

/*
 * ── Types ───────────────────────────────────────────────────────────────
 * Type record (72 bytes): +0 kind (TY_*)  +8 a  +16 b  +24 c
 *   +32 size  +40 align  +48 sigIL spelling (C string)  +56 name (C string)
 *   +64 a union's tag width in bytes (0 = the default single byte)
 * The meaning of a, b and c depends on the kind; it is noted beside each one.
 */
public const TYPE_SIZE: i64 = 72;
public const TA: i64        = 8;
public const TB: i64        = 16;
public const TC: i64        = 24;
public const TSIZE: i64     = 32;
public const TALIGN: i64    = 40;
public const TSIG: i64      = 48;
public const TNAME: i64     = 56;
public const TTAG: i64      = 64; // TY_UNION: the tag's width (a C enum's backing type, book 26.4.3)

// type kinds
public const TY_ERROR: i64  = 1; // poison: an error was already reported
public const TY_VOID: i64   = 2;
public const TY_BOOL: i64   = 3;
public const TY_INT: i64    = 4; // a bits, b signed
public const TY_CHAR: i64   = 5;
public const TY_F32: i64    = 6;
public const TY_F64: i64    = 7;
public const TY_STR: i64    = 8;  // fat { data: ptr[u8], len: u64 }
public const TY_CSTR: i64   = 9;  // thin NUL-terminated
public const TY_PTR: i64    = 10; // a pointee
public const TY_ARRAY: i64  = 11; // a element, b count
public const TY_STORE: i64  = 12; // c store declaration node
public const TY_FUNC: i64   = 13; // a parameter type list (TY_LIST), c return type
public const TY_NULL: i64   = 14;
public const TY_ULIT: i64   = 15; // an integer literal not yet given a type
public const TY_FLIT: i64   = 16; // a float literal not yet given a type
public const TY_RAWPTR: i64 = 17; // rawptr / voidptr
public const TY_NS: i64     = 18; // a namespace (io, a module, a store name)
public const TY_TYPE: i64   = 19; // a type used as a value (io.out[int])
public const TY_LIST: i64   = 20; // a cons cell: a item, b next

// sum types (book ch. 12, 14, 23) and the meta-types (book 1.1)
public const TY_UNION: i64   = 21; // a variant list  b count  c declaration (enum store / errset) or 0
public const TY_TUPLE: i64   = 22; // a TY_LIST of member types (variant payloads)
public const TY_CLOSURE: i64 = 23; // a parameter types (TY_LIST), c return type; { code, env }
public const TY_SLICE: i64   = 24; // a element: a view { data: ptr[T], len: u64 } (book 2.2.4)
public const TY_META: i64    = 28; // a meta-type (book 1.1): TA = family (MF_*), TNAME its name
public const TY_SYM: i64     = 30; // a symbolic formula (book 21.4): compile time only
public const TY_ANY: i64     = 31; // the top type (book 1.9, 5.3): { type_id: u64, addr: rawptr }
public const TY_IFACE: i64   = 32; // an interface value (book 17.13): c the interface declaration; { self: rawptr, table: rawptr }
public const TY_CODE: i64    = 33; // code as a value (book 22.4): an @ast tree or a generator's result; compile time only

// a meta-type's family (TY_META: TA)
public const MF_NUM: i64       = 1;
public const MF_WORD: i64      = 2;
public const MF_LOGICAL: i64   = 3;
public const MF_ARRAY: i64     = 4;
public const MF_CONTAINER: i64 = 5;
public const MF_MATH: i64      = 6;
public const MF_AGGREGATE: i64 = 7;
public const MF_STRUCTYPE: i64 = 8;
public const MF_OPTYPE: i64    = 9;
public const MF_CALLABLE: i64  = 10;
public const MF_PTR: i64       = 11;
public const MF_UNION: i64     = 12;
public const MF_VARIABLE: i64  = 13;
public const MF_META: i64      = 14;
// the callable sub-families (book 1.8): func and closure are told apart by type;
// MF_FUNC / MF_CLOSURE lie within MF_CALLABLE as MF_STRUCTYPE / MF_OPTYPE lie within MF_AGGREGATE
public const MF_FUNC: i64    = 15;
public const MF_CLOSURE: i64 = 16;
public const MF_COUNT: i64   = 17;

// Variant record (48 bytes): +0 name (0 = anonymous)  +8 name length
//   +16 payload type (0 = tag only)  +24 next  +32 discriminant
//   +40 ordinal (dense index for compiler bookkeeping, never an ABI tag)
public const VAR_SIZE: i64 = 48;
public const VNAME: i64    = 0;
public const VLEN: i64     = 8;
public const VPAY: i64     = 16;
public const VNEXT: i64    = 24;
public const VIDX: i64     = 32;
public const VORD: i64     = 40;

/*
 * ── Symbols ─────────────────────────────────────────────────────────────
 * Symbol record (152 bytes): +0 kind (SK_*)  +8 name  +16 name length
 *   +24 type  +32 declaration node  +40 flags (SF_*)  +48 id (codegen slot)
 *   +56 next (hash chain or scope chain)  +64 constant value  +72 constant known (1)
 *   +80 owner store (for ops/fields)  +88 aux
 *   +96 the module (= source id) that declares the symbol
 *   +104 a local's next symbol in its name-hash bucket
 *   +112 a local's depth in the scope stack (1 = outermost)
 *   +120 the safety pass's function generation of SSFIDX
 *   +128 the binding's entry in that pass's table
 *   +136 the safety pass's function generation of SSFDEP
 *   +144 cells [entry index, next] of the entries rooted here
 */
public const SYM_SIZE: i64 = 160;
public const SK: i64       = 0;
public const SNAME: i64    = 8;
public const SLEN: i64     = 16;
public const STYPE: i64    = 24;
public const SDECL: i64    = 32;
public const SFLAGS: i64   = 40;
public const SID: i64      = 48;
public const SNEXT: i64    = 56;
public const SVAL: i64     = 64;
public const SKNOWN: i64   = 72;
public const SOWNER: i64   = 80;
public const SAUX: i64     = 88;
public const SMOD: i64     = 96;
public const SHNEXT: i64   = 104;
public const SPOS: i64     = 112;
public const SSFGEN: i64   = 120;
public const SSFIDX: i64   = 128;
public const SSFDGEN: i64  = 136;
public const SSFDEP: i64   = 144;
public const SBECAUSE: i64 = 152; // a symbol's provenance node (the type annotation or initializer)

// symbol kinds
public const SK_FUNC: i64    = 1;
public const SK_STORE: i64   = 2;
public const SK_CONST: i64   = 3;
public const SK_GLOBAL: i64  = 4;
public const SK_LOCAL: i64   = 5;
public const SK_PARAM: i64   = 6;
public const SK_TYPE: i64    = 7;
public const SK_NS: i64      = 8;
public const SK_OP: i64      = 9;
public const SK_FIELD: i64   = 10;
public const SK_VARIANT: i64 = 11;
public const SK_ALIAS: i64   = 12; // use[item from m (as name)]: SAUX = the target symbol
public const SK_IFACE: i64   = 13; // interface Name { ... } (book 17.13): STYPE = its TY_IFACE

// symbol flags
public const SF_MUT: i64      = 1;
public const SF_BYREF: i64    = 2;  // a store parameter: the slot holds an address
public const SF_GENERIC: i64  = 4;  // a generic function or store (instantiated on use)
public const SF_CAPTURE: i64  = 8;  // a closure capture: SAUX = env offset, SID = 1 for borrow
public const SF_CHECKED: i64  = 16; // a function whose body was checked (on demand, for CTE)
public const SF_EXPORTED: i64 = 32; // a use-binding of `export use` (book 20.5): part of the module's export table

/*
 * ── Semantic annotations stored on nodes after checking ─────────────────
 *   N_IDENT:  NE = symbol
 *   N_APPLY:  NE = target symbol, NF = application kind (AK_*)
 *   N_MEMBER: NE = symbol (field / op / const), NF = member kind (AK_*)
 */
public const AK_CALL: i64     = 1;  // f[args]
public const AK_INDEX: i64    = 2;  // a[i]
public const AK_INSTANCE: i64 = 3;  // store[x = 1, ...]
public const AK_OPCALL: i64   = 4;  // inst.op[args]: instance + op
public const AK_OUT: i64      = 5;  // io.out[x] / io.out[T][x] (builtin until std/io lands)
public const AK_TYPEAPP: i64  = 6;  // io.out[T]: a type argument, not yet applied
public const AK_FIELD: i64    = 7;  // inst.field
public const AK_CONSTREF: i64 = 8;  // Store.CONST / module.CONST
public const AK_FUNCREF: i64  = 9;  // module.func / Store.op as a callee
public const AK_PRINT: i64    = 10; // io.print[s]
public const AK_LEN: i64      = 11; // s.len / a.len
public const AK_SIZEOF: i64   = 12; // sizeof(T)
public const AK_VARIANT: i64  = 13; // Name.Variant / Ok[..] / Err[..]: a variant constructor (NE = variant)
public const AK_TAG: i64      = 14; // u.tag
public const AK_MODREF: i64   = 15; // module.member: NE = the member symbol
public const AK_PANIC: i64    = 16; // panic[msg] (book 23.x: R012)
public const AK_SLICE: i64    = 17; // x[a..b] / x[:] (book 6.10)
public const AK_TAKE: i64     = 18; // take[place] (book 5.10): NE = the place
public const AK_SWAP: i64     = 19; // swap[place, v]
public const AK_OLD: i64      = 20; // old[expr] in a postcondition: NE = its capture
public const AK_MATH: i64     = 21; // dot / cross / norm / transpose: NE = which (1-4)
public const AK_RTCALL: i64   = 22; // a runtime refinement helper (__sigma_is_prime, ...): NE = which
public const AK_ANYAS: i64    = 23; // any as T: the payload when the type id is T, else R003
public const AK_BITCAST: i64  = 24; // bitcast[v, T] (book 7.9): NE = T
public const AK_VIEW: i64     = 25; // view[p, n] (book 3.3.5): a slice from raw parts
public const AK_IN: i64       = 26; // io.in[place]: one value from stdin into the place (bool: read)
public const AK_SCAN: i64     = 27; // io.scan[p1, p2, ...]: io.in for each place, left to right
public const AK_VLOAD: i64    = 28; // volatile_load[p]: a load sigil never merges or drops
public const AK_VSTORE: i64   = 29; // volatile_store[p, v]
public const AK_ZORK: i64     = 30; // @zork[...] in a comptime function: reported when evaluated (book 23.21)
public const AK_DROP: i64     = 31; // drop[c] (book 31.1.1): free an owned closure's environment
public const AK_CODE: i64     = 32; // a field or method of a code value (book 22.7), run at compile time
public const AK_PERFORM: i64  = 34; // E.op[args]: an operation of an effect (book 17.9.5), NE = the op
public const AK_CLOG: i64     = 33; // @compileLog[...] in a comptime function: printed when evaluated (book 22.10)
public const AK_GENCALL: i64  = 35; // a generator called for its code inside a generator: it runs when that one does (book 22.15.4)
public const AK_INSERT: i64   = 36; // @insert[g[...]], until the call is checked: its code takes the call's place

// ── Fixed types ─────────────────────────────────────────────────────────
// ty_named[TN_*]: the fixed types by number (one extern for sema)
public const TN_BOOL: i64   = 1;
public const TN_NULL: i64   = 2;
public const TN_I64: i64    = 3;
public const TN_U8: i64     = 4;
public const TN_TYPE: i64   = 5;
public const TN_NS: i64     = 6;
public const TN_STR: i64    = 7;
public const TN_RAWPTR: i64 = 8;
public const TN_F64: i64    = 9;
public const TN_ULIT: i64   = 10;
public const TN_U64: i64    = 11;
public const TN_SYM: i64    = 12;
public const TN_CSTR: i64   = 13;
public const TN_CHAR: i64   = 14;
public const TN_FLIT: i64   = 15;
public const TN_F32: i64    = 16;
public const TN_ANY: i64    = 17;
