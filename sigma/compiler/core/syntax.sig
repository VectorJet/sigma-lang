/*
 * core/syntax.sig — every feature's keywords (KW_*) and node kinds (N_*), in one table.
 *
 * Each section belongs to the feature that implements those constructs
 * (features/<feature>/); that feature's token.sig registers its keywords with the
 * lexer and its ast.sig has the accessors for its node kinds. The numbers are fixed:
 * the keyword range starts at KW_BASE in core/defs.sig.
 *
 * The kinds live here, not in each token.sig, so a module imports them with
 * `use[... from syntax]` (resolved like defs, through -L sigma/compiler/core)
 * instead of copying them: feature directories can use reserved words
 * (comptime, match, timeline, use), which the `use` parser accepts in module
 * path position without making them legal identifiers elsewhere.
 */

// ── asm (features/asm) ──
public const N_ATNAME: i64   = 63; // a,b name (with @)
public const N_RAWBLOCK: i64 = 64; // a @asm/@sigil name node  b,c raw text

// ── bindings (features/bindings) ──
public const KW_EXPR: i64 = 202;
public const KW_MUT: i64  = 207;
public const KW_SET: i64  = 240;

public const N_BIND: i64   = 9;  // a,b name  c type  d init  (expr / mut)
public const N_SET: i64    = 21; // a place  b value  c operator token (T_EQ or T_x+100)
public const N_ASSIGN: i64 = 36; // limit slots: a place  b value  c operator token

// ── closures (features/closures) ──
public const KW_CLOSURE: i64 = 259;

public const N_CLOSURE: i64 = 69; // a captures  b params  c ret  d body

// ── comptime (features/comptime) ──
public const KW_COMPTIME: i64 = 212;

public const N_COMPTIME: i64 = 34; // a block
public const N_SYMEVAL: i64  = 73; // @eval[g, x = v, ...]: a the formula application

// ── contracts (features/contracts) ──
public const N_ASSERT: i64 = 74; // a refinement check after a binding / set: a condition (R011)

// ── controlflow (features/controlflow) ──
public const KW_IF: i64       = 232;
public const KW_ELIF: i64     = 233;
public const KW_ELSE: i64     = 234;
public const KW_BREAK: i64    = 237;
public const KW_CONTINUE: i64 = 297;
public const KW_GUARD: i64    = 298;
public const KW_RETURN: i64   = 238;
public const KW_HALT: i64     = 239;

public const N_BLOCK: i64     = 20; // a statements
public const N_RETURN: i64    = 22; // a value or 0
public const N_BREAK: i64     = 23;
public const N_CONTINUE: i64  = 81;
public const N_GUARD: i64     = 82; // a condition  b failure block
public const N_HALT: i64      = 24;
public const N_IF: i64        = 25; // a cond  b then  c else (block / N_IF / 0)
public const N_BLOCKEXPR: i64 = 68; // a block (if/match used as values are their own kinds)

// ── declarations (features/declarations) ──
public const KW_STORE: i64   = 201;
public const KW_CONST: i64   = 206;
public const KW_TYPE: i64    = 208;
public const KW_EXPORT: i64  = 214;
public const KW_PUBLIC: i64  = 215;
public const KW_PRIVATE: i64 = 216;
public const KW_ERRSET: i64  = 225;

public const N_PROGRAM: i64 = 1;  // a items
public const N_STORE: i64   = 5;  // a,b name  c members  d constraint (type node)
public const N_FIELD: i64   = 6;  // a,b name  c type  d default
public const N_VARIANT: i64 = 7;  // a,b name  c payload types
public const N_CONST: i64   = 8;  // a,b name  c type  d init
public const N_TYPEDEF: i64 = 10; // a,b name  c type
public const N_ERRSET: i64  = 13; // a,b name  c variants
public const N_OPAQUE: i64  = 15; // a,b keyword text  c body tokens start  d count
public const N_SYNTAX: i64  = 83; // syntax CAT word pattern => G; (book 22.17): a,b the word  c pattern (N_STR literals, N_PARAM captures: c the kind, F_MUT a repetition)  d category (1 expr, 2 stmt, 3 item)  e the generator (N_IDENT)  f for an imported form, the name its module is imported as
public const N_ATTR: i64    = 16; // #[...], pre/post/inv, hooks: a,b name  c condition / target / expression  d derive list
public const N_BASE: i64    = 35; // a param ident  b value  c block

// ── defer (features/defer) ──
public const N_DEFER: i64 = 33; // a stmt  (F_ERR: errdefer)

// ── effects (features/effects) ──
public const KW_PURE: i64     = 218;
public const KW_READONLY: i64 = 219;
public const KW_EFFECT: i64   = 221;

public const N_DEFAULTS: i64 = 76; // defaults[immutable, effects, capabilities]; (book 18.11): flags 1 immutable, 2 effects, 4 capabilities
public const N_HANDLE: i64   = 84; // handle { } with { }: a body block  b arms (N_HARM)
public const N_HARM: i64     = 85; // a handler arm: a the op's path  b parameters  c block
public const N_RESUME: i64   = 86; // resume v;: a value, or 0

// ── errors (features/errors) ──
public const N_TRY: i64   = 59; // a operand (expr?)
public const N_CATCH: i64 = 60; // a operand  b binding  c handler

// ── expressions (features/expressions) ──
public const KW_TRUE: i64  = 281;
public const KW_FALSE: i64 = 282;
public const KW_INFTY: i64 = 283;
public const KW_ADDR: i64  = 284;
public const KW_DEREF: i64 = 285;
public const KW_AND: i64   = 286;
public const KW_OR: i64    = 287;
public const KW_NOR: i64   = 288;
public const KW_XOR: i64   = 289;
public const KW_NOT: i64   = 290;
public const KW_AS: i64    = 291;

public const N_EXPRSTMT: i64 = 32; // a expr (F_NOSEMI: last expression, no ';')
public const N_INT: i64      = 40; // a,b text
public const N_FLOAT: i64    = 41; // a,b text
public const N_STR: i64      = 42; // a,b token text (with quotes; F_RAW for r"")
public const N_CHAR: i64     = 43; // a,b token text
public const N_BYTE: i64     = 44; // a,b token text
public const N_BOOL: i64     = 45; // a 0/1
public const N_NULL: i64     = 46;
public const N_INFTY: i64    = 47;
public const N_IDENT: i64    = 48; // a,b name (keyword type names too; c = keyword kind)
public const N_MEMBER: i64   = 49; // a object  b,c name
public const N_APPLY: i64    = 50; // a callee  b args  (F_PAREN for f(...))
public const N_UNARY: i64    = 51; // a operator token  b operand
public const N_BINARY: i64   = 52; // a operator token  b lhs  c rhs
public const N_ADDR: i64     = 53; // a operand
public const N_DEREF: i64    = 54; // a operand  b width type or 0
public const N_AS: i64       = 55; // a operand  b type
public const N_NAMEDARG: i64 = 56; // a,b name  c value  d operator token (T_EQ, T_x+100)
public const N_TUPLE: i64    = 57; // a elements
public const N_RANGE: i64    = 58; // a lo (or 0)  b hi (or 0)
public const N_ARRAYLIT: i64 = 61; // a elements

// ── functions (features/functions) ──
public const KW_FUNC: i64 = 200;
public const KW_OP: i64   = 203;

public const N_FUNC: i64   = 2; // a,b name  c params  d ret type  e body  f generics
public const N_OPDECL: i64 = 3; // as N_FUNC (an op inside a store)
public const N_PARAM: i64  = 4; // a,b name  c type  d mode (KW_NOESCAPE/INOUT/OWN or 0)

// ── generics (features/generics) ──
public const N_CONSTRAINT: i64 = 75; // constraint Name[T] { op ...; } / interface Name { ... }: a store body

// ── interop (features/interop) ──
public const KW_FOREIGN: i64 = 213;

public const N_FOREIGN: i64 = 14; // a lang (N_STR)  c decls

// ── loops (features/loops) ──
public const KW_LIMIT: i64 = 235;
public const KW_OVER: i64  = 242;

public const N_LIMIT: i64 = 26; // a init  b cond  c step  d body
public const N_OVER: i64  = 27; // a,b name  c from  d to  e step  f body

// ── match (features/match) ──
public const KW_MATCH: i64 = 236;

public const N_MATCH: i64      = 28; // a scrutinee  b arms
public const N_ARM: i64        = 29; // a pattern  b guard  c body
public const N_WILD: i64       = 62; // _ in patterns
public const N_VARIANTPAT: i64 = 70; // match pattern bound to a variant: a variant  b bindings (N_IDENT list)

// ── math (features/math) ──
public const KW_COMPLEX: i64 = 248;
public const KW_MATRIX: i64  = 257;
public const KW_TENSOR: i64  = 258;

public const N_WRT: i64 = 72; // f wrt x inside grad[...]: a f, b x

// ── ownership (features/ownership) ──
public const KW_UNSAFE: i64   = 220;
public const KW_NOESCAPE: i64 = 226;
public const KW_INOUT: i64    = 227;
public const KW_OWN: i64      = 228;
public const KW_ISOLATED: i64 = 229;

// ── timeline (features/timeline) ──
public const N_TIMELINE: i64 = 71; // timeline { entries }: a block

// ── types (features/types) ──
public const KW_INT: i64       = 246;
public const KW_FLOAT: i64     = 247;
public const KW_BYTE: i64      = 249;
public const KW_BIT: i64       = 250;
public const KW_BOOL: i64      = 251;
public const KW_CHAR: i64      = 252;
public const KW_STR: i64       = 253;
public const KW_CSTR: i64      = 254;
public const KW_PTR: i64       = 255;
public const KW_ARRAY: i64     = 256;
public const KW_NULL: i64      = 261;
public const KW_VOID: i64      = 262;
public const KW_ANY: i64       = 263;
public const KW_RAWPTR: i64    = 264;
public const KW_VOIDPTR: i64   = 265;
public const KW_SYM: i64       = 266;
public const KW_NUM: i64       = 267;
public const KW_WORD: i64      = 268;
public const KW_LOGICAL: i64   = 269;
public const KW_CONTAINER: i64 = 270;
public const KW_CALLABLE: i64  = 271;
public const KW_AGGREGATE: i64 = 272;
public const KW_STRUCTYPE: i64 = 273;
public const KW_OPTYPE: i64    = 274;
public const KW_TUPLE: i64     = 275;
public const KW_VARIABLE: i64  = 276;
public const KW_SLICE: i64     = 277;
public const KW_RAWSLICE: i64  = 278;
public const KW_RAW: i64       = 280;

public const N_TYPEFUNC: i64  = 65; // func[...] return[R]: a params  b ret
public const N_TYPEUNION: i64 = 66; // a member types

// ── unions (features/unions) ──
public const KW_UNION: i64 = 260;

// ── use (features/use) ──
public const KW_USE: i64 = 295;

public const N_USE: i64  = 11; // a path (N_IDENT list)  c alias (N_IDENT)  d items
public const N_MODE: i64 = 12; // a,b name

/*
 * ── contextual words (infrastructure/lexer) ──
 * Names everywhere else (book Appendix B), words to the parser in one place: the
 * lexer's intern table gives each the id below, so the parser compares a token's
 * id instead of its text. Every other identifier's id is above W_LAST.
 */
public const W_ADDRESS: i64     = 1;
public const W_BASE: i64        = 2;
public const W_BENCH: i64       = 3;
public const W_CAPS: i64        = 4;
public const W_COMPTIME: i64    = 5;
public const W_CONSTRAINT: i64  = 6;
public const W_DEFAULTS: i64    = 7;
public const W_DEFER: i64       = 8;
public const W_DERIVE: i64      = 9;
public const W_ENV: i64         = 10;
public const W_ERRDEFER: i64    = 11;
public const W_EVAL: i64        = 12;
public const W_FROM: i64        = 13;
public const W_FUNC: i64        = 14;
public const W_INTERFACE: i64   = 15;
public const W_INTERNC: i64     = 16;
public const W_INV: i64         = 17;
public const W_INVARIANT: i64   = 18;
public const W_LINK: i64        = 19;
public const W_MODE: i64        = 20;
public const W_NUM: i64         = 21;
public const W_ON: i64          = 22;
public const W_ONERROR: i64     = 23;
public const W_PACKED: i64      = 24;
public const W_POST: i64        = 25;
public const W_PRE: i64         = 26;
public const W_PRED: i64        = 27;
public const W_PREDICATE: i64   = 28;
public const W_REVERSE: i64     = 29;
public const W_SECTION: i64     = 30;
public const W_SHOULD_FAIL: i64 = 31;
public const W_SKIP: i64        = 32;
public const W_STEP: i64        = 33;
public const W_SWAP: i64        = 34;
public const W_SYNTAX: i64      = 35;
public const W_TAKE: i64        = 36;
public const W_TARGETS: i64     = 37;
public const W_TEST: i64        = 38;
public const W_TIMELINE: i64    = 39;
public const W_TIMEOUT: i64     = 40;
public const W_TO: i64          = 41;
public const W_UNSAFE: i64      = 42;
public const W_UNTIL: i64       = 43;
public const W_VOID: i64        = 44;
public const W_W: i64           = 45;
public const W_WHERE: i64       = 46;
public const W_WRT: i64         = 47;
public const W_X: i64           = 48;
public const W_ZORK: i64        = 49;
public const W_ABORT: i64       = 50;
public const W_HANDLE: i64      = 51;
public const W_RESUME: i64      = 52;
public const W_WITH: i64        = 53;
public const W_LAST: i64        = 53;
