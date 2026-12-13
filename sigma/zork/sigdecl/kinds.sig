// zork/sigdecl/kinds — the record kinds, qualifiers and flags of the sigdecl
// model (zork/sigdecl/model). Like a feature's token.sig, it owns constants
// that the modules reading them import.

// declaration kinds
public const SD_BINDING: i64 = 1;
public const SD_FUNC: i64    = 2;
public const SD_ALIAS: i64   = 3;
public const SD_STORE: i64   = 4;
public const SD_FIELD: i64   = 5;
public const SD_PARAM: i64   = 6;
public const SD_CONST: i64   = 7;
public const SD_TYPE: i64    = 8; // a bare type: a its type

// type kinds
public const SDT_NAMED: i64   = 20; // a name: a store, alias, interface or type parameter
public const SDT_PRIM: i64    = 21; // bool char f32 f64 str cstr rawptr void any
public const SDT_INT: i64     = 22; // c bits, SDF_SIGNED
public const SDT_RANGE: i64   = 23; // int[lo, hi]: name lo, c the hi record
public const SDT_PTR: i64     = 24; // a pointee
public const SDT_SLICE: i64   = 25; // a element
public const SDT_ARRAY: i64   = 26; // a element, name the count
public const SDT_FUNC: i64    = 27; // b parameter types, a return type
public const SDT_CLOSURE: i64 = 28; // as SDT_FUNC
public const SDT_OPTION: i64  = 29; // a inner
public const SDT_RESULT: i64  = 30; // a ok, b err
public const SDT_UNION: i64   = 31; // b members
public const SDT_QUAL: i64    = 32; // c SDQ_*, a inner
public const SDT_APPLY: i64   = 33; // a generic type applied: name, b arguments
public const SDT_LIT: i64     = 34; // a literal argument: name its text
public const SDT_UNKNOWN: i64 = 35; // a type shape sigdecl does not know yet

// qualifiers (SDT_QUAL: c)
public const SDQ_OWN: i64      = 1;
public const SDQ_MUT: i64      = 2;
public const SDQ_INOUT: i64    = 3;
public const SDQ_NOESCAPE: i64 = 4;
public const SDQ_ISOLATED: i64 = 5;

// flags
public const SDF_MUT: i64      = 1;
public const SDF_PUBLIC: i64   = 2;
public const SDF_EXPORT: i64   = 4;
public const SDF_PURE: i64     = 8;
public const SDF_ISOLATED: i64 = 16;
public const SDF_UNSAFE: i64   = 32;
public const SDF_COMPTIME: i64 = 64;
public const SDF_FOREIGN: i64  = 128;
public const SDF_PRED: i64     = 256;
public const SDF_EFFECT: i64   = 512;
public const SDF_GENERIC: i64  = 1024;
public const SDF_NOALIAS: i64  = 2048;
public const SDF_READONLY: i64 = 4096;
public const SDF_SIGNED: i64   = 8192;
public const SDF_INIT: i64     = 16384; // a binding with an initial value
public const SDF_OP: i64       = 32768; // an op of a store (an SD_FUNC)

// grammar row modes (zork/sigdecl/grammar)
public const SDG_BOTH: i64  = 0; // written and read
public const SDG_PARSE: i64 = 1; // read only
public const SDG_GEN: i64   = 2; // written only
