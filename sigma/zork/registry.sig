/*
 * zork/registry — Zork's data, read into zork/tables at zork_init.
 *
 * The codes, explanations and idioms are std::zork source (book 23.21): one
 * `@zork` declaration per line, the same declarations a library writes for
 * its own codes. They are embedded from the standard library:
 *
 *   lib/std/zork/catalog.sig  @zork code[CODE, SEVERITY, TITLE, SECTIONS];  (generated from the book)
 *   lib/std/zork/explain.sig  @zork explain[CODE, why|fix, TEXT, REASON];  (book 23.14)
 *   lib/std/zork/idioms.sig   @zork idiom[PATTERN, WHY, FIX];             (parser error path only)
 *   lib/std/zork/nouns.sig    @zork noun[TYPE, NOUN, GLOSS, plural];      (what a type is called)
 *
 * and the word lexicon, which is not a declaration, from registry/:
 *
 *   registry/lexicon.reg      POS  WORD  [FORM=VALUE ...]                  (book 23.13)
 *
 * tools/zork/checkreg.sigs checks the files; this reader trusts them and skips
 * what it does not understand. A line that is not a `@zork` declaration (the
 * module header, comments) is skipped.
 *
 * @embedFile paths are relative to the repository's root SIGMA.toml, wherever
 * the tool that links zork (sigc, later sigld) is built from.
 */

use[
    buf_byte,
    buf_cstr_copy,
    buf_mem,
    buf_new,
    byte_of,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    from rt
];
use[
    zork_cat_add,
    zork_idm_add,
    zork_lex_add,
    zork_lex_set,
    zork_noun_add,
    zork_schema_add,
    zork_tpl_add,
    from sigma::zork::tables
];

const CATALOG: str = @embedFile["sigma/lib/std/zork/catalog.sig"];
const LEXICON: str = @embedFile["sigma/zork/registry/lexicon.reg"];
const EXPLAIN: str = @embedFile["sigma/lib/std/zork/explain.sig"];
const IDIOMS: str  = @embedFile["sigma/lib/std/zork/idioms.sig"];
const NOUNS: str   = @embedFile["sigma/lib/std/zork/nouns.sig"];
const SCHEMAS: str = @embedFile["sigma/lib/std/zork/schemas.sig"];

// what a registry line is read as
const REG_LEXICON: i64 = 2;
const REG_SIG: i64     = 5; // a std::zork source file: its @zork lines

// lexicon fields and parts of speech (zork/tables)
const LX_PLURAL: i64     = 2;
const LX_PAST: i64       = 3;
const LX_PARTICIPLE: i64 = 4;
const LX_ING: i64        = 5;
const LX_PRESENT3S: i64  = 6;
const LX_PIRATE: i64     = 7;
const POS_NOUN: i64      = 1;
const POS_VERB: i64      = 2;
const POS_ADJ: i64       = 3;
const POS_ADV: i64       = 4;

const CH_NL: i64         = 10;
const CH_CR: i64         = 13;
const CH_SPACE: i64      = 32;
const CH_HASH: i64       = 35;
const CH_EQ: i64         = 61;
const CH_DQUOTE: i64     = 34;
const CH_BACKSLASH: i64  = 92;
const CH_COMMA: i64      = 44;
const CH_LBRACK: i64     = 91;
const CH_UNDERSCORE: i64 = 95;

// the line being read: [G_at, G_end)
mut G_at: i64   = 0;
mut G_end: i64  = 0;
mut G_dend: i64 = 0; // the end of the whole file being read

export func zork_registry_load[] {
    @unsafe {
        zr_read[bitcast[CATALOG.data, i64], CATALOG.len as i64, REG_SIG];
        zr_read[bitcast[LEXICON.data, i64], LEXICON.len as i64, REG_LEXICON];
        zr_read[bitcast[EXPLAIN.data, i64], EXPLAIN.len as i64, REG_SIG];
        zr_read[bitcast[IDIOMS.data, i64], IDIOMS.len as i64, REG_SIG];
        zr_read[bitcast[NOUNS.data, i64], NOUNS.len as i64, REG_SIG];
        zr_read[bitcast[SCHEMAS.data, i64], SCHEMAS.len as i64, REG_SIG];
    };
}

// read every line of the n bytes at data as a `kind` line
export func zr_read[data: i64, n: i64, kind: i64] {
    expr end   = data +% n;
    set G_dend = end;
    mut p: i64 = data;
    limit[p < end] {
        mut e: i64 = p;
        limit[e < end && byte_of[e] != CH_NL][e +%= 1] {};
        set G_at  = p;
        set G_end = e;
        if[G_end > G_at && byte_of[G_end -% 1] == CH_CR] {
            set G_end -%= 1;
        };
        zr_line[kind];
        set p = e +% 1;
    };
}

export func zr_line[kind: i64] {
    zr_skip_spaces[];
    if[G_at >= G_end] {
        return;
    };
    if[kind == REG_SIG] {
        zr_sig_line[];
        return;
    };
    // a lexicon comment starts with `#`
    if[byte_of[G_at] == CH_HASH] {
        return;
    };
    zr_lexicon_line[];
}

// ── fields ──────────────────────────────────────────────────────────────

// spaces and line breaks (inside a @zork declaration's brackets)
func zr_skip_blank[] {
    limit[G_at < G_end && (byte_of[G_at] == CH_SPACE || byte_of[G_at] == CH_NL || byte_of[G_at] == CH_CR)][G_at +%= 1] {};
}

export func zr_skip_spaces[] {
    limit[G_at < G_end && byte_of[G_at] == CH_SPACE][G_at +%= 1] {};
}

// the bytes [p, e) as a new C string
export func zr_copy[p: i64, e: i64] return[i64] {
    expr b = buf_new[e -% p +% 1];
    buf_mem[b, p, e -% p];
    return buf_cstr_copy[b];
}

// the next space-separated field as a new C string, or 0 at the end of the line
export func zr_field[] return[i64] {
    zr_skip_spaces[];
    if[G_at >= G_end] {
        return 0;
    };
    expr start = G_at;
    limit[G_at < G_end && byte_of[G_at] != CH_SPACE][G_at +%= 1] {};
    return zr_copy[start, G_at];
}

// ── lexicon.reg: POS WORD [FORM=VALUE ...] ──────────────────────────────

export func zr_pos_named[name: i64] return[i64] {
    if[cstr_eq[name, "noun"] == 1] {
        return POS_NOUN;
    };
    if[cstr_eq[name, "verb"] == 1] {
        return POS_VERB;
    };
    if[cstr_eq[name, "adj"] == 1] {
        return POS_ADJ;
    };
    if[cstr_eq[name, "adv"] == 1] {
        return POS_ADV;
    };
    return 0;
}

// the lexicon field a FORM name sets, or 0
export func zr_form_named[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "plural"] == 1] {
        return LX_PLURAL;
    };
    if[range_is[p, n, "past"] == 1] {
        return LX_PAST;
    };
    if[range_is[p, n, "participle"] == 1] {
        return LX_PARTICIPLE;
    };
    if[range_is[p, n, "ing"] == 1] {
        return LX_ING;
    };
    if[range_is[p, n, "present3s"] == 1] {
        return LX_PRESENT3S;
    };
    if[range_is[p, n, "pirate"] == 1] {
        return LX_PIRATE;
    };
    return 0;
}

// a FORM value: _ stands for a space
export func zr_value[p: i64, e: i64] return[i64] {
    expr b     = buf_new[e -% p +% 1];
    mut q: i64 = p;
    limit[q < e][q +%= 1] {
        if[byte_of[q] == CH_UNDERSCORE] {
            buf_byte[b, CH_SPACE];
        } else {
            buf_byte[b, byte_of[q]];
        };
    };
    return buf_cstr_copy[b];
}

export func zr_lexicon_line[] {
    expr pos  = zr_pos_named[zr_field[]];
    expr text = zr_field[];
    if[pos == 0 || text == 0] {
        return;
    };
    expr w        = zork_lex_add[text, pos];
    mut form: i64 = zr_field[];
    limit[form != 0] {
        mut eq: i64 = form;
        limit[byte_of[eq] != 0 && byte_of[eq] != CH_EQ][eq +%= 1] {};
        expr k = zr_form_named[form, eq -% form];
        if[k != 0 && byte_of[eq] == CH_EQ] {
            zork_lex_set[w, k, zr_value[eq +% 1, form +% cstr_len[cstr_at[form]]]];
        };
        set form = zr_field[];
    };
}

// ── std::zork source: @zork FORM[ARG, ...]; ─────────────────────────────

const ZR_MAXARGS: i64 = 16;
mut G_args: i64       = 0; // the current declaration's arguments (C strings)
mut G_nargs: i64      = 0;

func zr_arg[i: i64] return[i64] {
    @unsafe {
        if[i >= G_nargs] {
            return 0;
        };
        return deref[bitcast[G_args +% i *% 8, rawptr], i64];
    };
}

// a string literal at G_at, unescaped, as a new C string; 0 if none
func zr_string[] return[i64] {
    if[G_at >= G_end || byte_of[G_at] != CH_DQUOTE] {
        return 0;
    };
    set G_at +%= 1;
    expr b = buf_new[64];
    limit[G_at < G_end && byte_of[G_at] != CH_DQUOTE][G_at +%= 1] {
        mut c: i64 = byte_of[G_at];
        if[c == CH_BACKSLASH && G_at +% 1 < G_end] {
            set G_at +%= 1;
            set c = byte_of[G_at];
            if[c == 110] {
                set c = CH_NL;
            } elif[c == 116] {
                set c = 9;
            };
        };
        buf_byte[b, c];
    };
    set G_at +%= 1;
    return buf_cstr_copy[b];
}

// a bare word (a severity, why / fix) at G_at as a new C string
func zr_word[] return[i64] {
    expr start = G_at;
    limit[G_at < G_end && ((byte_of[G_at] >= 97 && byte_of[G_at] <= 122) || (byte_of[G_at] >= 65 && byte_of[G_at] <= 90) || byte_of[G_at] == CH_UNDERSCORE)][G_at +%= 1] {};
    if[G_at == start] {
        return 0;
    };
    return zr_copy[start, G_at];
}

// `@zork code[...]`, `explain[...]` or `idiom[...]` on the current line
export func zr_sig_line[] {
    @unsafe {
        if[G_end -% G_at < 7 || range_is[G_at, 6, "@zork "] == 0] {
            return;
        };
        set G_at +%= 6;
        expr form = zr_word[];
        if[form == 0 || G_at >= G_end || byte_of[G_at] != CH_LBRACK] {
            return;
        };
        set G_at +%= 1;
        // the arguments may go on over several lines (sigc fmt splits a long
        // list one per line, with a trailing comma)
        set G_end = G_dend;
        if[G_args == 0] {
            fe_perm_begin[];
            set G_args = fe_alloc[ZR_MAXARGS *% 8];
            fe_perm_end[];
        };
        set G_nargs = 0;
        limit[G_at < G_end && G_nargs < ZR_MAXARGS] {
            zr_skip_blank[];
            mut a: i64 = zr_string[];
            if[a == 0] {
                set a = zr_word[];
            };
            if[a == 0] {
                break;
            };
            set deref[bitcast[G_args +% G_nargs *% 8, rawptr], i64] = a;
            set G_nargs +%= 1;
            zr_skip_blank[];
            if[G_at < G_end && byte_of[G_at] == CH_COMMA] {
                set G_at +%= 1;
            } else {
                break;
            };
        };
        if[cstr_eq[form, "code"] == 1 && G_nargs >= 3] {
            mut refs: i64 = zr_arg[3];
            if[refs != 0 && cstr_len[cstr_at[refs]] == 0] {
                set refs = 0;
            };
            // the catalog's severity letter: e(rror) w(arning) f(atal) r(etired)
            zork_cat_add[zr_arg[0], zr_copy[zr_arg[1], zr_arg[1] +% 1], refs, zr_arg[2]];
        } elif[cstr_eq[form, "explain"] == 1 && G_nargs >= 3] {
            // `fix "-"` says the code has no fix for this reason: no fix row
            if[cstr_eq[zr_arg[1], "fix"] == 1 && cstr_eq[zr_arg[2], "-"] == 1] {
                return;
            };
            zork_tpl_add[zr_arg[0], zr_arg[3], zr_arg[1], zr_arg[2]];
        } elif[cstr_eq[form, "noun"] == 1 && G_nargs >= 2] {
            mut gloss: i64 = zr_arg[2];
            if[gloss != 0 && cstr_len[cstr_at[gloss]] == 0] {
                set gloss = 0;
            };
            mut plural: i64 = 0;
            if[zr_arg[3] != 0 && cstr_eq[zr_arg[3], "plural"] == 1] {
                set plural = 1;
            };
            zork_noun_add[zr_arg[0], zr_arg[1], gloss, plural];
        } elif[cstr_eq[form, "schema"] == 1 && G_nargs >= 2] {
            zork_schema_add[zr_arg[0], G_args +% 8, G_nargs -% 1];
        } elif[cstr_eq[form, "idiom"] == 1 && G_nargs >= 3] {
            zork_idm_add[zr_arg[0], zr_arg[1], zr_arg[2]];
        };
    };
}
