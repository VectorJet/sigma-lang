// compiler/production/defs.sig — constants shared by every frontend module.
// tools/compiler-tools/feprep.sig (build.sig, and tools/compiler-tools/sigc0.sh) prepends this file's
// constants to each module before compiling it, so a constant is defined
// once here and read everywhere.

// ── Token record (32 bytes) ─────────────────────────────────────────────
//   +0  kind (T_* or KW_BASE + keyword id)
//   +8  pointer to the token's source text
//   +16 length of that text in bytes
//   +24 position: line << 24 | column (both 1-based)
const[int][TOK_SIZE] = 32;

// ── Token kinds ─────────────────────────────────────────────────────────
const[int][T_EOF] = 1;
const[int][T_IDENT] = 2;
const[int][T_INT] = 3;        // decimal / 0x / 0b, '_' separators
const[int][T_FLOAT] = 4;
const[int][T_STR] = 5;        // "..." and """...""" (escapes decoded later)
const[int][T_RSTR] = 6;       // r"..." and r"""...""" (no escapes)
const[int][T_CHAR] = 7;       // 'c'  (char, a u32 scalar)
const[int][T_BYTE] = 8;       // b'c' (u8)
const[int][T_RAWBLOCK] = 9;   // the body of @asm { ... } / @sigil { ... }
const[int][T_ATNAME] = 10;    // @name: intrinsics and hooks (@embedFile, @before)

const[int][T_LPAREN] = 20;
const[int][T_RPAREN] = 21;
const[int][T_LBRACK] = 22;
const[int][T_RBRACK] = 23;
const[int][T_LBRACE] = 24;
const[int][T_RBRACE] = 25;
const[int][T_COMMA] = 26;
const[int][T_SEMI] = 27;
const[int][T_COLON] = 28;
const[int][T_DCOLON] = 29;    // :: module paths (book 18.5.1)
const[int][T_DOT] = 30;
const[int][T_DOTDOT] = 31;
const[int][T_EQ] = 32;        // =
const[int][T_FATARROW] = 33;  // =>
const[int][T_ARROW] = 34;     // ->
const[int][T_QUESTION] = 35;
const[int][T_HASH] = 36;
const[int][T_AT] = 37;

// operators (compound assignment form = operator + T_ASSIGN_OFS)
const[int][T_PLUS] = 40;
const[int][T_MINUS] = 41;
const[int][T_STAR] = 42;
const[int][T_SLASH] = 43;
const[int][T_PERCENT] = 44;
const[int][T_CARET] = 45;     // ^  exponentiation
const[int][T_STARSTAR] = 46;  // ** array repeat
const[int][T_PLUSPLUS] = 47;  // ++ concatenation
const[int][T_SHL] = 48;
const[int][T_SHR] = 49;
const[int][T_ROTL] = 50;      // <<|
const[int][T_ROTR] = 51;      // >>|
const[int][T_LT] = 52;
const[int][T_GT] = 53;
const[int][T_LE] = 54;
const[int][T_GE] = 55;
const[int][T_EQEQ] = 56;
const[int][T_NE] = 57;
const[int][T_AMP] = 58;
const[int][T_XOR] = 59;       // ^^ bitwise xor
const[int][T_PIPE] = 60;
const[int][T_ANDAND] = 61;
const[int][T_OROR] = 62;
const[int][T_BANG] = 63;
const[int][T_TILDE] = 64;
const[int][T_PLUSW] = 65;     // +% wrapping
const[int][T_MINUSW] = 66;    // -%
const[int][T_STARW] = 67;     // *%
const[int][T_PLUSS] = 68;     // +| saturating
const[int][T_MINUSS] = 69;    // -|
const[int][T_STARS] = 70;     // *|
const[int][T_ASSIGN_OFS] = 100;  // T_PLUS + 100 is +=, and so on

// ── Keywords (Appendix B): kind = KW_BASE + id ──────────────────────────
const[int][KW_BASE] = 200;
const[int][KW_FUNC] = 200;
const[int][KW_STORE] = 201;
const[int][KW_EXPR] = 202;
const[int][KW_OP] = 203;
const[int][KW_EVAL] = 204;
const[int][KW_PRED] = 205;
const[int][KW_CONST] = 206;
const[int][KW_MUT] = 207;
const[int][KW_TYPE] = 208;
const[int][KW_MODE] = 209;
const[int][KW_TIMELINE] = 210;
const[int][KW_PREDICATE] = 211;
const[int][KW_COMPTIME] = 212;
const[int][KW_FOREIGN] = 213;
const[int][KW_EXPORT] = 214;
const[int][KW_PUBLIC] = 215;
const[int][KW_PRIVATE] = 216;
const[int][KW_DERIVE] = 217;
const[int][KW_PURE] = 218;
const[int][KW_READONLY] = 219;
const[int][KW_UNSAFE] = 220;
const[int][KW_EFFECT] = 221;
const[int][KW_CONSTRAINT] = 222;
const[int][KW_INTERFACE] = 223;
const[int][KW_DEFAULTS] = 224;
const[int][KW_ERRSET] = 225;
const[int][KW_NOESCAPE] = 226;
const[int][KW_INOUT] = 227;
const[int][KW_OWN] = 228;
const[int][KW_ISOLATED] = 229;
const[int][KW_TAKE] = 230;
const[int][KW_SWAP] = 231;
const[int][KW_IF] = 232;
const[int][KW_ELIF] = 233;
const[int][KW_ELSE] = 234;
const[int][KW_LIMIT] = 235;
const[int][KW_MATCH] = 236;
const[int][KW_BREAK] = 237;
const[int][KW_CONTINUE] = 297;
const[int][KW_GUARD] = 298;
const[int][KW_RETURN] = 238;
const[int][KW_HALT] = 239;
const[int][KW_SET] = 240;
const[int][KW_BASEKW] = 241;   // `base`
const[int][KW_OVER] = 242;
const[int][KW_TO] = 243;
const[int][KW_STEP] = 244;
const[int][KW_REVERSE] = 245;
const[int][KW_INT] = 246;
const[int][KW_FLOAT] = 247;
const[int][KW_COMPLEX] = 248;
const[int][KW_BYTE] = 249;
const[int][KW_BIT] = 250;
const[int][KW_BOOL] = 251;
const[int][KW_CHAR] = 252;
const[int][KW_STR] = 253;
const[int][KW_CSTR] = 254;
const[int][KW_PTR] = 255;
const[int][KW_ARRAY] = 256;
const[int][KW_MATRIX] = 257;
const[int][KW_TENSOR] = 258;
const[int][KW_CLOSURE] = 259;
const[int][KW_UNION] = 260;
const[int][KW_NULL] = 261;
const[int][KW_VOID] = 262;
const[int][KW_ANY] = 263;
const[int][KW_RAWPTR] = 264;
const[int][KW_VOIDPTR] = 265;
const[int][KW_SYM] = 266;
const[int][KW_NUM] = 267;
const[int][KW_WORD] = 268;
const[int][KW_LOGICAL] = 269;
const[int][KW_CONTAINER] = 270;
const[int][KW_CALLABLE] = 271;
const[int][KW_AGGREGATE] = 272;
const[int][KW_STRUCTYPE] = 273;
const[int][KW_OPTYPE] = 274;
const[int][KW_TUPLE] = 275;
const[int][KW_VARIABLE] = 276;
const[int][KW_SLICE] = 277;
const[int][KW_RAWSLICE] = 278;
const[int][KW_RANGE] = 279;
const[int][KW_RAW] = 280;
const[int][KW_TRUE] = 281;
const[int][KW_FALSE] = 282;
const[int][KW_INFTY] = 283;
const[int][KW_ADDR] = 284;
const[int][KW_DEREF] = 285;
const[int][KW_AND] = 286;
const[int][KW_OR] = 287;
const[int][KW_NOR] = 288;
const[int][KW_XOR] = 289;
const[int][KW_NOT] = 290;
const[int][KW_AS] = 291;
const[int][KW_OF] = 292;
const[int][KW_SIZE] = 293;
const[int][KW_WRT] = 294;
const[int][KW_USE] = 295;
const[int][KW_FROM] = 296;
const[int][KW_LAST] = 298;

// ── Diagnostics ─────────────────────────────────────────────────────────
// phases (the [Zork][Phase] banner, book 23.12)
const[int][PH_LEXER] = 1;
const[int][PH_PARSE] = 2;
const[int][PH_SEMANTIC] = 3;
const[int][PH_CODEGEN] = 4;
const[int][PH_DRIVER] = 5;
const[int][PH_WARNING] = 6;

// ── AST node record (96 bytes) ──────────────────────────────────────────
//   +0 kind (N_*)   +8 pos (line << 24 | col)   +16 source id
//   +24 a  +32 b  +40 c  +48 d  +56 e  +64 f  (kind-specific, below)
//   +72 next (sibling in a list)   +80 ty (set by the semantic pass)
//   +88 flags (F_*)
const[int][NODE_SIZE] = 160;
const[int][NK] = 0;
const[int][NPOS] = 8;
const[int][NSRC] = 16;
const[int][NA] = 24;
const[int][NB] = 32;
const[int][NC] = 40;
const[int][ND] = 48;
const[int][NE] = 56;
const[int][NF] = 64;
const[int][NNEXT] = 72;
const[int][NTY] = 80;
const[int][NFLAGS] = 88;
const[int][NSYM] = 96;
const[int][NTOKS] = 104;  // declarations: the module's token array (to re-parse generics)
const[int][NTOKI] = 112;  //   the index of the declaration's keyword token
const[int][NTOKN] = 120;  //   the token count
const[int][NCON] = 128;   // functions: their contract clauses (N_ATTR list; c = condition)   // a declaration's symbol (set by the semantic pass)
const[int][NSPANT] = 136;  // top-level items: the token array they were parsed from
const[int][NSPAN0] = 144;  //   the index of their first token (modifiers included)
const[int][NSPAN1] = 152;  //   one past their last token (book 18.12: interfaces)

// A name is (a = text pointer, b = length) unless noted.
// declarations
const[int][N_PROGRAM] = 1;     // a items
const[int][N_FUNC] = 2;        // a,b name  c params  d ret type  e body  f generics
const[int][N_OPDECL] = 3;      // as N_FUNC (an op inside a store)
const[int][N_PARAM] = 4;       // a,b name  c type  d mode (KW_NOESCAPE/INOUT/OWN or 0)
const[int][N_STORE] = 5;       // a,b name  c members  d constraint (type node)
const[int][N_FIELD] = 6;       // a,b name  c type  d default
const[int][N_VARIANT] = 7;     // a,b name  c payload types
const[int][N_CONST] = 8;       // a,b name  c type  d init
const[int][N_BIND] = 9;        // a,b name  c type  d init  (expr / mut expr)
const[int][N_TYPEDEF] = 10;    // a,b name  c type
const[int][N_USE] = 11;        // a path (N_IDENT list)  c alias (N_IDENT)  d items
const[int][N_MODE] = 12;       // a,b name
const[int][N_ERRSET] = 13;     // a,b name  c variants
const[int][N_FOREIGN] = 14;    // a lang (N_STR)  c decls
const[int][N_OPAQUE] = 15;     // a,b keyword text  c body tokens start  d count
const[int][N_ATTR] = 16;       // #[...]: a expr list
// statements
const[int][N_BLOCK] = 20;      // a statements
const[int][N_SET] = 21;        // a place  b value  c operator token (T_EQ or T_x+100)
const[int][N_RETURN] = 22;     // a value or 0
const[int][N_BREAK] = 23;
const[int][N_HALT] = 24;
const[int][N_CONTINUE] = 81;
const[int][N_GUARD] = 82;       // a condition  b failure block
const[int][N_IF] = 25;         // a cond  b then  c else (block / N_IF / 0)
const[int][N_LIMIT] = 26;      // a init  b cond  c step  d body
const[int][N_OVER] = 27;       // a,b name  c from  d to  e step  f body
const[int][N_MATCH] = 28;      // a scrutinee  b arms
const[int][N_ARM] = 29;        // a pattern  b guard  c body
const[int][N_EVAL] = 30;       // a expr
const[int][N_OPSTMT] = 31;     // a expr
const[int][N_EXPRSTMT] = 32;   // a expr (F_NOSEMI: last expression, no ';')
const[int][N_DEFER] = 33;      // a stmt  (F_ERR: errdefer)
const[int][N_COMPTIME] = 34;   // a block
const[int][N_BASE] = 35;       // a param ident  b value  c block
const[int][N_ASSIGN] = 36;     // limit slots: a place  b value  c operator token
// expressions
const[int][N_INT] = 40;        // a,b text
const[int][N_FLOAT] = 41;      // a,b text
const[int][N_STR] = 42;        // a,b token text (with quotes; F_RAW for r"")
const[int][N_CHAR] = 43;       // a,b token text
const[int][N_BYTE] = 44;       // a,b token text
const[int][N_BOOL] = 45;       // a 0/1
const[int][N_NULL] = 46;
const[int][N_INFTY] = 47;
const[int][N_IDENT] = 48;      // a,b name (keyword type names too; c = keyword kind)
const[int][N_MEMBER] = 49;     // a object  b,c name
const[int][N_APPLY] = 50;      // a callee  b args  (F_PAREN for f(...))
const[int][N_UNARY] = 51;      // a operator token  b operand
const[int][N_BINARY] = 52;     // a operator token  b lhs  c rhs
const[int][N_ADDR] = 53;       // a operand
const[int][N_DEREF] = 54;      // a operand  b width type or 0
const[int][N_AS] = 55;         // a operand  b type
const[int][N_NAMEDARG] = 56;   // a,b name  c value  d operator token (T_EQ, T_x+100)
const[int][N_TUPLE] = 57;      // a elements
const[int][N_RANGE] = 58;      // a lo (or 0)  b hi (or 0)
const[int][N_TRY] = 59;        // a operand (expr?)
const[int][N_CATCH] = 60;      // a operand  b binding  c handler
const[int][N_ARRAYLIT] = 61;   // a elements
const[int][N_WILD] = 62;       // _ in patterns
const[int][N_ATNAME] = 63;     // a,b name (with @)
const[int][N_RAWBLOCK] = 64;   // a @asm/@sigil name node  b,c raw text
const[int][N_TYPEFUNC] = 65;   // func[...] return[R]: a params  b ret
const[int][N_TYPEUNION] = 66;  // a member types
const[int][N_EVALEXPR] = 67;   // eval[expr]: a expr
const[int][N_BLOCKEXPR] = 68;  // a block (if/match used as values are their own kinds)
const[int][N_CLOSURE] = 69;    // a captures  b params  c ret  d body

// node flags
const[int][F_MUT] = 1;
const[int][F_PUBLIC] = 2;
const[int][F_PRIVATE] = 4;
const[int][F_EXPORT] = 8;
const[int][F_PURE] = 16;
const[int][F_ISOLATED] = 32;
const[int][F_UNSAFE] = 64;
const[int][F_NOSEMI] = 128;
const[int][F_PAREN] = 256;
const[int][F_RAW] = 512;
const[int][F_PATH] = 512;     // N_MEMBER written with '::' (book 18.5.1)
const[int][F_REVERSE] = 1024;
const[int][F_ERR] = 2048;
const[int][F_READONLY] = 4096;
const[int][F_COMPTIME] = 8192;
const[int][F_FOREIGN] = 16384;
const[int][F_OWN] = 32768;
const[int][F_VARIADIC] = 131072;  // a foreign function taking `...`
const[int][F_UNSAFE_FFI] = 262144; // #[unsafe_ffi]: foreign calls were verified (book 26.9)
const[int][F_CONTRACT_OFF] = 524288; // unsafe contract_off (book 17.4)
const[int][F_MACRO] = 1048576;   // comptime func returning expr: spliced, never run
const[int][F_UNTIL] = 2097152;   // over[i = a until b]: b excluded
const[int][F_PRED] = 4194304;    // pred / predicate: a pure bool function usable as a refinement
const[int][F_EFFECT] = 16777216; // effect[state] / effect[io]: the stateful level, declared (book 18.11)
const[int][F_IFACE] = 8388608;   // an interface (book 17.13): a constraint whose ops carry contracts
const[int][F_ZORK] = 33554432;   // zork handler Name { op handle[...] } (book 23.9)
const[int][F_NOCHECK] = 67108864;   // an index proven in bounds: no runtime check (book 6.10, 27.5.1)
const[int][F_UNCHECKED] = 134217728;
const[int][F_INTERNC] = 268435456; // a function an internc block defines (book 26.4.1): C ABI, no libc // #[unchecked]: the function's bounds checks are removed (book 27.5.1)
const[int][F_PACKED] = 536870912; // #[packed] / store[packed]: no field padding (book 26.5)
const[int][F_INTERNAL] = 2147483648; // `internal` visibility: the declaring package only (book 18.7)
const[int][F_UNION] = 1073741824; // store[union]: every field at offset 0 (a C union, book 26.4.3)

// build options (-Z / -C), opt_set / opt_on in rt
const[int][OPT_CONTRACT_OFF] = 1;    // -Z contract-off: no contract checks (book 17.4)
const[int][OPT_REPORT_CHECKS] = 2;   // -Z report-checks: W031 / W037 for inserted checks
const[int][OPT_DENY_UNCHECKED] = 4;  // -Z deny-unchecked: an unprovable check is S084
const[int][OPT_NO_BOUNDS] = 8;       // -C bounds-check=off (book 27.5.1)
const[int][OPT_UNSAFE_PTRS] = 16;    // -C unsafe-pointers: the pointer capabilities everywhere (book 5.15)
const[int][OPT_UNSAFE_UNION] = 32;   // -C unsafe-union-cast: union as without R003 (book 5.15)
const[int][OPT_INTERNALS] = 128;     // -C internals: `internal` members of other packages are visible (book 18.7)
const[int][OPT_LIBRARY] = 64;        // --library: no main is expected (a build.sig library target)
const[int][F_RAWBODY] = 65536;   // a function whose body is @sigil / @asm

// ── Types (compiler/production/types.sig) ──────────────────────────────────────────
// Type record (72 bytes): +0 kind (TY_*)  +8 a  +16 b  +24 c
//   +32 size  +40 align  +48 sigIL spelling (C string)  +56 name (C string)
//   +64 a union's tag width in bytes (0 = the default single byte)
const[int][TYPE_SIZE] = 72;
const[int][TA] = 8;           // a bitfield store: the backing width in bits
const[int][TB] = 16;
const[int][TC] = 24;
const[int][TSIZE] = 32;
const[int][TALIGN] = 40;
const[int][TSIG] = 48;
const[int][TNAME] = 56;
const[int][TTAG] = 64;        // TY_UNION: the tag's width (a C enum's backing type, book 26.4.3)
const[int][TY_ERROR] = 1;     // poison: an error was already reported
const[int][TY_VOID] = 2;
const[int][TY_BOOL] = 3;
const[int][TY_INT] = 4;       // a bits, b signed
const[int][TY_CHAR] = 5;
const[int][TY_F32] = 6;
const[int][TY_F64] = 7;
const[int][TY_STR] = 8;       // fat { data: ptr[u8], len: u64 }
const[int][TY_CSTR] = 9;      // thin NUL-terminated
const[int][TY_PTR] = 10;      // a pointee
const[int][TY_ARRAY] = 11;    // a element, b count
const[int][TY_STORE] = 12;    // c store declaration node
const[int][TY_FUNC] = 13;     // a parameter type list (TY_LIST), c return type
const[int][TY_NULL] = 14;
const[int][TY_ULIT] = 15;     // an integer literal not yet given a type
const[int][TY_FLIT] = 16;     // a float literal not yet given a type
const[int][TY_RAWPTR] = 17;   // rawptr / voidptr
const[int][TY_NS] = 18;       // a namespace (io, a module, a store name)
const[int][TY_TYPE] = 19;     // a type used as a value (io.out[int])
const[int][TY_LIST] = 20;     // a cons cell: a item, b next

// ── Symbols ─────────────────────────────────────────────────────────────
// Symbol record (96 bytes): +0 kind (SK_*)  +8 name  +16 name length
//   +24 type  +32 declaration node  +40 flags (SF_*)  +48 id (codegen slot)
//   +56 next (hash chain or scope chain)  +64 constant value
//   +72 constant known (1)  +80 owner store (for ops/fields)  +88 aux
const[int][SYM_SIZE] = 152;
const[int][SK] = 0;
const[int][SNAME] = 8;
const[int][SLEN] = 16;
const[int][STYPE] = 24;
const[int][SDECL] = 32;
const[int][SFLAGS] = 40;
const[int][SID] = 48;
const[int][SNEXT] = 56;
const[int][SVAL] = 64;
const[int][SKNOWN] = 72;
const[int][SOWNER] = 80;
const[int][SAUX] = 88;
const[int][SHNEXT] = 104;  // a local's next symbol in its name-hash bucket
const[int][SPOS] = 112;    // a local's depth in the scope stack (1 = outermost)
const[int][SSFGEN] = 120;  // the safety pass's function generation of SSFIDX
const[int][SSFIDX] = 128;  // the binding's entry in that pass's table
const[int][SSFDGEN] = 136; // the safety pass's function generation of SSFDEP
const[int][SSFDEP] = 144;  // cells [entry index, next] of the entries rooted here
const[int][SMOD] = 96;     // the module (= source id) that declares the symbol
const[int][SK_FUNC] = 1;
const[int][SK_STORE] = 2;
const[int][SK_CONST] = 3;
const[int][SK_GLOBAL] = 4;
const[int][SK_LOCAL] = 5;
const[int][SK_PARAM] = 6;
const[int][SK_TYPE] = 7;
const[int][SK_NS] = 8;
const[int][SK_OP] = 9;
const[int][SK_FIELD] = 10;
const[int][SK_VARIANT] = 11;
const[int][SK_ALIAS] = 12;    // use[item from m (as name)]: SAUX = the target symbol
const[int][SF_MUT] = 1;
const[int][SF_BYREF] = 2;     // a store parameter: the slot holds an address
const[int][SF_GENERIC] = 4;   // a generic function or store (instantiated on use)
const[int][SF_CHECKED] = 16;  // a function whose body was checked (on demand, for CTE)
const[int][SF_CAPTURE] = 8;
const[int][SF_EXPORTED] = 32; // a use-binding of `export use` (book 20.5): part of the module's export table   // a closure capture: SAUX = env offset, SID = 1 for borrow

// semantic annotations stored on nodes after checking
//   N_IDENT:  NE = symbol
//   N_APPLY:  NE = target symbol, NF = application kind (AK_*)
//   N_MEMBER: NE = symbol (field / op / const), NF = member kind (AK_*)
const[int][AK_CALL] = 1;      // f[args]
const[int][AK_INDEX] = 2;     // a[i]
const[int][AK_INSTANCE] = 3;  // store[x = 1, ...]
const[int][AK_OPCALL] = 4;    // inst.op[args]: instance + op
const[int][AK_OUT] = 5;       // io.out[x] / io.out[T][x] (builtin until std/io lands)
const[int][AK_TYPEAPP] = 6;   // io.out[T]: a type argument, not yet applied
const[int][AK_FIELD] = 7;     // inst.field
const[int][AK_CONSTREF] = 8;  // Store.CONST / module.CONST
const[int][AK_FUNCREF] = 9;   // module.func / Store.op as a callee
const[int][AK_PRINT] = 10;    // io.print[s]
const[int][AK_LEN] = 11;      // s.len / a.len
const[int][AK_SIZEOF] = 12;   // sizeof(T)

// ── Sum types (book ch. 12, 14, 23) ─────────────────────────────────────
const[int][TY_UNION] = 21;    // a variant list  b count  c declaration (enum store / errset) or 0
const[int][TY_TUPLE] = 22;    // a TY_LIST of member types (variant payloads)
const[int][TY_CLOSURE] = 23;
const[int][TY_SLICE] = 24;
const[int][TY_META] = 28;     // a meta-type (book 1.1): TA = family (MF_*), TNAME its name
const[int][TY_ANY] = 31;      // the top type (book 1.9, 5.3): { type_id: u64, addr: rawptr }
const[int][TY_SYM] = 30;      // a symbolic formula (book 21.4): compile time only
const[int][MF_NUM] = 1;
const[int][MF_WORD] = 2;
const[int][MF_LOGICAL] = 3;
const[int][MF_ARRAY] = 4;
const[int][MF_CONTAINER] = 5;
const[int][MF_MATH] = 6;
const[int][MF_AGGREGATE] = 7;
const[int][MF_STRUCTYPE] = 8;
const[int][MF_OPTYPE] = 9;
const[int][MF_CALLABLE] = 10;
const[int][MF_PTR] = 11;
const[int][MF_UNION] = 12;
const[int][MF_VARIABLE] = 13;
const[int][MF_META] = 14;    // a element: a view { data: ptr[T], len: u64 } (book 2.2.4)  // a parameter types (TY_LIST), c return type; { code, env }
// Variant record (40 bytes): +0 name (0 = anonymous)  +8 name length
//   +16 payload type (0 = tag only)  +24 next  +32 index (the tag value)
const[int][VAR_SIZE] = 40;
const[int][VNAME] = 0;
const[int][VLEN] = 8;
const[int][VPAY] = 16;
const[int][VNEXT] = 24;
const[int][VIDX] = 32;
const[int][AK_VARIANT] = 13;  // Name.Variant / Ok[..] / Err[..]: a variant constructor (NE = variant)
const[int][AK_TAG] = 14;      // u.tag
const[int][AK_MODREF] = 15;   // module.member: NE = the member symbol
const[int][AK_PANIC] = 16;    // panic[msg] (book 23.x: R012)
const[int][AK_SLICE] = 17;    // x[a..b] / x[:] (book 6.10)
const[int][AK_TAKE] = 18;     // take[place] (book 5.10): NE = the place
const[int][AK_SWAP] = 19;     // swap[place, v]
const[int][AK_MATH] = 21;     // dot / cross / norm / transpose: NE = which (1-4)
const[int][AK_RTCALL] = 22;   // a runtime refinement helper (__sigma_is_prime, ...): NE = which
const[int][AK_ANYAS] = 23;
const[int][AK_BITCAST] = 24;  // bitcast[v, T] (book 7.9): NE = T
const[int][AK_IN] = 26;       // io.in[place]: one value from stdin into the place (bool: read)
const[int][AK_SCAN] = 27;     // io.scan[p1, p2, ...]: io.in for each place, left to right
const[int][AK_VIEW] = 25;     // view[p, n] (book 3.3.5): a slice from raw parts    // any as T: the payload when the type id is T, else R003
const[int][AK_VLOAD] = 28;    // volatile_load[p]: a load sigil never merges or drops
const[int][AK_VSTORE] = 29;   // volatile_store[p, v]
const[int][AK_OLD] = 20;      // old[expr] in a postcondition: NE = its capture
const[int][N_TIMELINE] = 71;   // timeline { entries }: a block
const[int][N_WRT] = 72;        // f wrt x inside grad[...]: a f, b x
const[int][N_SYMEVAL] = 73;    // eval num g[x = v, ...]: a the formula application
const[int][N_ASSERT] = 74;     // a refinement check after a binding / set: a condition (R011)
const[int][N_DEFAULTS] = 76;   // defaults[immutable, effects]; (book 18.11): flags 1 immutable, 2 effects
const[int][N_CONSTRAINT] = 75; // constraint Name[T] { op ...; } / interface Name { ... }: a store body
const[int][N_VARIANTPAT] = 70; // match pattern bound to a variant: a variant  b bindings (N_IDENT list)
// build files (book 24.3-24.7)
const[int][N_BUILD] = 77;      // build name { body }: a,b name  c statements
const[int][N_PROP] = 78;       // name = value; in a build body: a,b name  c value
const[int][N_LINK] = 79;       // link { section "s" address N; ... }: a entries
const[int][N_LINKSEC] = 80;    // a,b section name token (quoted)  c address expr

// ty_named[TN_*]: the fixed types by number (one extern for sema)
const[int][TN_BOOL] = 1;
const[int][TN_NULL] = 2;
const[int][TN_I64] = 3;
const[int][TN_U8] = 4;
const[int][TN_TYPE] = 5;
const[int][TN_NS] = 6;
const[int][TN_STR] = 7;
const[int][TN_RAWPTR] = 8;
const[int][TN_F64] = 9;
const[int][TN_ULIT] = 10;
const[int][TN_U64] = 11;
const[int][TN_SYM] = 12;
const[int][TN_CSTR] = 13;
const[int][TN_CHAR] = 14;
const[int][TN_FLIT] = 15;
const[int][TN_F32] = 16;
const[int][TN_ANY] = 17;
