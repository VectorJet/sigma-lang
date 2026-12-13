/*
 * zork/sigdecl/grammar — the English of Sigma types, written once.
 *
 * One table, both directions (Grammatical Framework's abstract/concrete
 * split). zork/sigdecl/explain writes a type from the first row of its kind
 * that is not parse-only. zork/sigdecl/declare reads a type by trying every
 * row in order, backtracking, and reports the furthest word it reached
 * (Attempto's stop point). So `explain` output always reads back.
 *
 * A row is [kind, sub, mode, pattern]:
 *   kind     SDT_*
 *   sub      SDT_PRIM: the Sigma name (C string); SDT_QUAL: the SDQ_* code;
 *            SDT_INT: 1 for the "byte" row (u8); otherwise 0
 *   mode     SDG_BOTH, SDG_PARSE (read only) or SDG_GEN (written only)
 *   pattern  space-separated tokens:
 *     word      a fixed word
 *     w1/w2     alternatives: written as w1, any one is read
 *     ^noun     the head noun: written in the plural when the phrase is
 *     word?     written, optional when read (also "," and ":")
 *     {T}       a type with its article         {T*} a type in the plural
 *     {T=}      a type, plural as the phrase    {T#} plural unless {N} is 1
 *     {Q}       a qualifier's inner type (written after ", " when that
 *               is a qualifier too)
 *     {E}       an error type: a bare name, else {T}
 *     {L}       "T, T or T" with articles
 *     {CALL}    "taking T and T and returning T"
 *     {N}       a count (digits)   {W} any word   {HI} any word, a literal
 *     {SIGN}    signed / unsigned  {BITS} "N-bit"
 */

use[
    SDG_BOTH,
    SDG_GEN,
    SDG_PARSE,
    SDQ_INOUT,
    SDQ_ISOLATED,
    SDQ_MUT,
    SDQ_NOESCAPE,
    SDQ_OWN,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_INT,
    SDT_OPTION,
    SDT_PRIM,
    SDT_PTR,
    SDT_QUAL,
    SDT_RANGE,
    SDT_RESULT,
    SDT_SLICE,
    SDT_UNION,
    from kinds
];
use[byte_of, cstr_addr, cstr_at, fe_alloc from rt];

const SDG_MAX: i64 = 64;
mut G_rows: i64    = 0; // [kind, sub, mode, pattern] x SDG_MAX
mut G_nrow: i64    = 0;

func row[kind: i64, sub_text: cstr, md: i64, pat_text: cstr] {
    expr sub = cstr_addr[sub_text];
    expr pat = cstr_addr[pat_text];
    @unsafe {
        expr at                                   = G_rows +% G_nrow *% 32;
        set deref[bitcast[at, rawptr], i64]       = kind;
        set deref[bitcast[at +% 8, rawptr], i64]  = sub;
        set deref[bitcast[at +% 16, rawptr], i64] = md;
        set deref[bitcast[at +% 24, rawptr], i64] = pat;
    };
    if[G_nrow < SDG_MAX -% 1] {
        set G_nrow +%= 1;
    };
}

// the rows, in the order they are read: longer and more specific first
func sdg_need[] {
    if[G_rows != 0] {
        return;
    };
    set G_rows = fe_alloc[SDG_MAX *% 32];
    row[SDT_QUAL, cstr_at[SDQ_OWN], SDG_BOTH, "owned/own {Q}"];
    row[SDT_QUAL, cstr_at[SDQ_MUT], SDG_BOTH, "mutable/mut {Q}"];
    row[SDT_QUAL, cstr_at[SDQ_INOUT], SDG_BOTH, "in-out/inout {Q}"];
    row[SDT_QUAL, cstr_at[SDQ_NOESCAPE], SDG_BOTH, "non-escaping/noescape {Q}"];
    row[SDT_QUAL, cstr_at[SDQ_ISOLATED], SDG_BOTH, "isolated {Q}"];
    row[SDT_OPTION, cstr_at[0], SDG_BOTH, "optional {T=}"];
    row[SDT_PTR, cstr_at[0], SDG_BOTH, "^pointer to {T}"];
    row[SDT_SLICE, cstr_at[0], SDG_BOTH, "^slice of {T*}"];
    row[SDT_ARRAY, cstr_at[0], SDG_BOTH, "^array of {N} {T#}"];
    row[SDT_FUNC, cstr_at[0], SDG_BOTH, "^function {CALL}"];
    row[SDT_CLOSURE, cstr_at[0], SDG_BOTH, "^closure {CALL}"];
    row[SDT_RESULT, cstr_at[0], SDG_BOTH, "^result :? {T} ,? or the? error {E}"];
    row[SDT_RESULT, cstr_at[0], SDG_PARSE, "^result of {T} or the? error? {E}"];
    row[SDT_UNION, cstr_at[0], SDG_BOTH, "^value that is {L}"];
    row[SDT_UNION, cstr_at[0], SDG_PARSE, "one of {L}"];
    row[SDT_RANGE, cstr_at[0], SDG_BOTH, "^integer from {W} to {HI}"];
    row[SDT_INT, cstr_at[0], SDG_BOTH, "{SIGN} {BITS} ^integer"];
    row[SDT_INT, cstr_at[0], SDG_PARSE, "{SIGN} ^integer/int/number"];
    row[SDT_INT, cstr_at[1], SDG_PARSE, "^byte"];
    row[SDT_PRIM, "f32", SDG_BOTH, "32-bit ^float"];
    row[SDT_PRIM, "f64", SDG_BOTH, "64-bit ^float"];
    row[SDT_PRIM, "bool", SDG_BOTH, "^boolean/bool"];
    row[SDT_PRIM, "char", SDG_BOTH, "^character/char"];
    row[SDT_PRIM, "cstr", SDG_BOTH, "NUL-terminated? C ^string"];
    row[SDT_PRIM, "str", SDG_BOTH, "^string/str"];
    row[SDT_PRIM, "rawptr", SDG_BOTH, "raw ^pointer"];
    row[SDT_PRIM, "voidptr", SDG_GEN, "raw ^pointer"];
    row[SDT_PRIM, "any", SDG_BOTH, "^value of any type"];
    row[SDT_PRIM, "any", SDG_PARSE, "any value?"];
    row[SDT_PRIM, "void", SDG_BOTH, "nothing/void"];
    row[SDT_PRIM, "byte", SDG_GEN, "^byte"];
    row[SDT_PRIM, "bit", SDG_GEN, "^bit"];
}

export func sdg_count[] return[i64] {
    sdg_need[];
    return G_nrow;
}

func sdg_get[i: i64, f: i64] return[i64] {
    sdg_need[];
    @unsafe {
        return deref[bitcast[G_rows +% i *% 32 +% f *% 8, rawptr], i64];
    };
}

export func sdg_kind[i: i64] return[i64] {
    return sdg_get[i, 0];
}

export func sdg_sub[i: i64] return[i64] {
    return sdg_get[i, 1];
}

export func sdg_mode[i: i64] return[i64] {
    return sdg_get[i, 2];
}

export func sdg_pat[i: i64] return[i64] {
    return sdg_get[i, 3];
}

// pattern tokens: sdg_tok skips spaces to the next token (or the NUL),
// sdg_toklen is its length
export func sdg_tok[p: i64] return[i64] {
    mut q: i64 = p;
    limit[byte_of[q] == 32] {
        set q +%= 1;
    };
    return q;
}

export func sdg_toklen[p: i64] return[i64] {
    mut n: i64 = 0;
    limit[byte_of[p +% n] != 0 && byte_of[p +% n] != 32] {
        set n +%= 1;
    };
    return n;
}
