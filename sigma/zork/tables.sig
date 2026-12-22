/*
 * zork/tables — the in-memory tables Zork reads: the code catalog, the word
 * lexicon and the explanation templates.
 *
 * zork/registry fills them at zork_init from the registry files
 */
// (sigma/zork/registry/*.reg); everything else only reads them. A record is a
// run of 8-byte fields holding numbers or C strings (0 for an empty string).

// ── record layouts ──────────────────────────────────────────────────────

// catalog record
use[
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_alloc,
    fe_exit,
    fe_perm_begin,
    fe_perm_end,
    fe_region_set,
    mem_eq,
    from rt
];
use[zork_registry_load from sigma::compiler::core::hooks];

const CAT_CODE: i64     = 0; // "S009"
const CAT_SEVERITY: i64 = 1; // "e" error, "w" warning, "f" fatal, "r" retired
const CAT_REFS: i64     = 2; // book sections, "8.6,8.9,8.11", or 0
const CAT_TITLE: i64    = 3; // the Appendix A description
const CAT_FIELDS: i64   = 4;
const CAT_MAX: i64      = 1024;

// lexicon record (one per word and part of speech)
const LX_WORD: i64       = 0;
const LX_POS: i64        = 1; // POS_* below
const LX_PLURAL: i64     = 2; // irregular forms, or 0 for the regular rule
const LX_PAST: i64       = 3;
const LX_PARTICIPLE: i64 = 4;
const LX_ING: i64        = 5;
const LX_PRESENT3S: i64  = 6;
const LX_PIRATE: i64     = 7; // the word in the pirate tone, or 0
const LX_FIELDS: i64     = 8;
const LX_MAX: i64        = 1024;

const POS_ANY: i64  = 0;
const POS_NOUN: i64 = 1;
const POS_VERB: i64 = 2;
const POS_ADJ: i64  = 3;
const POS_ADV: i64  = 4;

// template record
const TPL_CODE: i64   = 0;
const TPL_REASON: i64 = 1; // short reason key, or 0 for the code's default
const TPL_KIND: i64   = 2; // "why" or "fix"
const TPL_TEXT: i64   = 3;
const TPL_FIELDS: i64 = 4;
const TPL_MAX: i64    = 1024;

// idiom record (one per source-language pattern)
const IDM_PATTERN: i64 = 0; // the token pattern, `_` for a space
const IDM_WHY: i64     = 1;
const IDM_FIX: i64     = 2;
const IDM_FIELDS: i64  = 3;
const IDM_MAX: i64     = 64;

// noun record (book 23.21: @zork noun[TYPE, NOUN, GLOSS, NUMBER])
const NOUN_TYPE: i64   = 0; // the type it names: "str", "mut slice[u8]", "slice" (any slice), "Map"
const NOUN_TEXT: i64   = 1; // the noun phrase, without an article: "byte slice"
const NOUN_GLOSS: i64  = 2; // what the type is like, for "which is ...": "read-only text", or 0
const NOUN_PLURAL: i64 = 3; // 1 when the noun phrase is plural ("bytes"): verbs agree with it
const NOUN_FIELDS: i64 = 4;
const NOUN_MAX: i64    = 256;

mut G_noun: i64  = 0;
mut G_nnoun: i64 = 0;
mut G_cat: i64   = 0;
mut G_ncat: i64  = 0;
mut G_lex: i64   = 0;
mut G_nlex: i64  = 0;
mut G_tpl: i64   = 0;
mut G_ntpl: i64  = 0;
mut G_idm: i64   = 0;
mut G_nidm: i64  = 0;

// ── fields ──────────────────────────────────────────────────────────────

// the address of field k of record i in a table of nf-field records
export func zt_slot[table: i64, nf: i64, i: i64, k: i64] return[i64] {
    return table +% (i *% nf +% k) *% 8;
}

export func zt_get[table: i64, nf: i64, i: i64, k: i64] return[i64] {
    @unsafe {
        return deref[bitcast[zt_slot[table, nf, i, k], rawptr], i64];
    };
}

export func zt_put[table: i64, nf: i64, i: i64, k: i64, v: i64] {
    @unsafe {
        set deref[bitcast[zt_slot[table, nf, i, k], rawptr], i64] = v;
    };
}

export func zt_full[n: i64, max: i64, what_text: cstr] {
    if[n >= max] {
        err_cstr["zork: the "];
        err_cstr[what_text];
        err_cstr[" table is full\n"];
        fe_exit[3];
    };
}

// zork_init defers the registry: most runs report nothing, and every
// compile unit is a process, so reading it at startup cost each one. The
// first use of any table reads it.
mut G_zt_lazy: i64 = 0;

export func zork_tables_defer[] {
    set G_zt_lazy = 1;
}

func zt_need[] {
    if[G_zt_lazy == 1] {
        set G_zt_lazy = 0;
        // the registry lives as long as the process (rt: regions)
        expr was = fe_region_set[0];
        zork_registry_load[];
        fe_region_set[was];
    };
}

export func zork_tables_init[] {
    set G_cat   = fe_alloc[CAT_MAX *% CAT_FIELDS *% 8];
    set G_lex   = fe_alloc[LX_MAX *% LX_FIELDS *% 8];
    set G_tpl   = fe_alloc[TPL_MAX *% TPL_FIELDS *% 8];
    set G_idm   = fe_alloc[IDM_MAX *% IDM_FIELDS *% 8];
    set G_noun  = fe_alloc[NOUN_MAX *% NOUN_FIELDS *% 8];
    set G_nnoun = 0;
    set G_ncat  = 0;
    set G_nlex  = 0;
    set G_ntpl  = 0;
    set G_nidm  = 0;
}

// ── the code catalog ────────────────────────────────────────────────────

export func zork_cat_add[code: i64, severity: i64, refs: i64, title: i64] {
    zt_need[];
    zt_full[G_ncat, CAT_MAX, "catalog"];
    zt_put[G_cat, CAT_FIELDS, G_ncat, CAT_CODE, code];
    zt_put[G_cat, CAT_FIELDS, G_ncat, CAT_SEVERITY, severity];
    zt_put[G_cat, CAT_FIELDS, G_ncat, CAT_REFS, refs];
    zt_put[G_cat, CAT_FIELDS, G_ncat, CAT_TITLE, title];
    set G_ncat += 1;
}

// the catalog record of code ("S009"), or -1 when the book lacks it
export func zork_cat_find[code: i64] return[i64] {
    zt_need[];
    if[code == 0] {
        return 0 -% 1;
    };
    mut i: i64 = 0;
    limit[i < G_ncat][i +%= 1] {
        if[cstr_eq[zt_get[G_cat, CAT_FIELDS, i, CAT_CODE], cstr_at[code]] == 1] {
            return i;
        };
    };
    return 0 -% 1;
}

// the severity letter: 101 'e', 119 'w', 102 'f' or 114 'r'
export func zork_cat_severity[i: i64] return[i64] {
    zt_need[];
    @unsafe {
        return deref[bitcast[zt_get[G_cat, CAT_FIELDS, i, CAT_SEVERITY], rawptr], u8] as i64;
    };
}

// "8.6,8.9,8.11", or 0
export func zork_cat_refs[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_cat, CAT_FIELDS, i, CAT_REFS];
}

export func zork_cat_title[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_cat, CAT_FIELDS, i, CAT_TITLE];
}

// ── the word lexicon ────────────────────────────────────────────────────

// a new lexicon record for word (a C string) as part of speech pos; its forms
// start out regular (0) and are set with zork_lex_set
export func zork_lex_add[word_text: i64, pos: i64] return[i64] {
    zt_need[];
    zt_full[G_nlex, LX_MAX, "lexicon"];
    expr i = G_nlex;
    zt_put[G_lex, LX_FIELDS, i, LX_WORD, word_text];
    zt_put[G_lex, LX_FIELDS, i, LX_POS, pos];
    set G_nlex += 1;
    return i;
}

// set field k (LX_PLURAL ... LX_PIRATE) of lexicon record i
export func zork_lex_set[i: i64, k: i64, v: i64] {
    zt_need[];
    zt_put[G_lex, LX_FIELDS, i, k, v];
}

// the lexicon record of the n-byte word at p as part of speech pos
// (POS_ANY: the first one listed), or -1
export func zork_lex_find[p: i64, n: i64, pos: i64] return[i64] {
    zt_need[];
    mut i: i64 = 0;
    limit[i < G_nlex][i +%= 1] {
        expr w: cstr = cstr_at[zt_get[G_lex, LX_FIELDS, i, LX_WORD]];
        if[mem_eq[cstr_addr[w], cstr_len[w], cstr_at[p], n] == 1] {
            if[pos == POS_ANY || zt_get[G_lex, LX_FIELDS, i, LX_POS] == pos] {
                return i;
            };
        };
    };
    return 0 -% 1;
}

// field k (LX_*) of lexicon record i: a C string, or 0
export func zork_lex_field[i: i64, k: i64] return[i64] {
    zt_need[];
    return zt_get[G_lex, LX_FIELDS, i, k];
}

// ── the explanation templates ───────────────────────────────────────────

export func zork_tpl_add[code: i64, reason: i64, kind: i64, text: i64] {
    zt_need[];
    zt_full[G_ntpl, TPL_MAX, "template"];
    zt_put[G_tpl, TPL_FIELDS, G_ntpl, TPL_CODE, code];
    zt_put[G_tpl, TPL_FIELDS, G_ntpl, TPL_REASON, reason];
    zt_put[G_tpl, TPL_FIELDS, G_ntpl, TPL_KIND, kind];
    zt_put[G_tpl, TPL_FIELDS, G_ntpl, TPL_TEXT, text];
    set G_ntpl += 1;
}

export func zork_tpl_count[] return[i64] {
    zt_need[];
    return G_ntpl;
}

export func zork_tpl_code[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_tpl, TPL_FIELDS, i, TPL_CODE];
}

export func zork_tpl_reason[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_tpl, TPL_FIELDS, i, TPL_REASON];
}

export func zork_tpl_kind[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_tpl, TPL_FIELDS, i, TPL_KIND];
}

export func zork_tpl_text[i: i64] return[i64] {
    zt_need[];
    return zt_get[G_tpl, TPL_FIELDS, i, TPL_TEXT];
}

// ── the idiom registry ──────────────────────────────────────────────────

export func zork_idm_add[pattern: i64, why: i64, fix: i64] {
    zt_need[];
    zt_full[G_nidm, IDM_MAX, "idiom"];
    zt_put[G_idm, IDM_FIELDS, G_nidm, IDM_PATTERN, pattern];
    zt_put[G_idm, IDM_FIELDS, G_nidm, IDM_WHY, why];
    zt_put[G_idm, IDM_FIELDS, G_nidm, IDM_FIX, fix];
    set G_nidm += 1;
}

export func zork_idm_why[i: i64] return[cstr] {
    zt_need[];
    return cstr_at[zt_get[G_idm, IDM_FIELDS, i, IDM_WHY]];
}

export func zork_idm_fix[i: i64] return[cstr] {
    zt_need[];
    return cstr_at[zt_get[G_idm, IDM_FIELDS, i, IDM_FIX]];
}

// ── type nouns (book 23.21: what Zork calls a type in a sentence) ─────────

// add or replace the noun for a type; a later declaration (a library's own)
// replaces an earlier one for the same type
export func zork_noun_add[ty: i64, text: i64, gloss: i64, plural: i64] {
    zt_need[];
    mut i: i64 = 0;
    limit[i < G_nnoun][i +%= 1] {
        if[cstr_eq[zt_get[G_noun, NOUN_FIELDS, i, NOUN_TYPE], cstr_at[ty]] == 1] {
            break;
        };
    };
    if[i == G_nnoun] {
        zt_full[G_nnoun, NOUN_MAX, "noun"];
        set G_nnoun += 1;
    };
    zt_put[G_noun, NOUN_FIELDS, i, NOUN_TYPE, ty];
    zt_put[G_noun, NOUN_FIELDS, i, NOUN_TEXT, text];
    zt_put[G_noun, NOUN_FIELDS, i, NOUN_GLOSS, gloss];
    zt_put[G_noun, NOUN_FIELDS, i, NOUN_PLURAL, plural];
}

// the noun record whose type is exactly the n bytes at p, or -1
func zt_noun_exact[p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_nnoun][i +%= 1] {
        expr t: cstr = cstr_at[zt_get[G_noun, NOUN_FIELDS, i, NOUN_TYPE]];
        if[cstr_len[t] == n && mem_eq[cstr_addr[t], n, cstr_at[p], n] == 1] {
            return i;
        };
    };
    return 0 -% 1;
}

/*
 * the noun record for the type text ty (a C string), or -1. The most
 * specific entry wins: the whole text ("mut slice[u8]"), then its head before
 * the first '[' ("mut slice"), then, for a path, the last segment
 * ("std::map::Map[K, V]" -> "Map[K, V]" -> "Map").
 */
export func zork_noun_find[ty: i64] return[i64] {
    zt_need[];
    if[ty == 0] {
        return 0 -% 1;
    };
    mut p: i64 = ty;
    mut n: i64 = cstr_len[cstr_at[ty]];
    limit[n > 0] {
        expr whole = zt_noun_exact[p, n];
        if[whole >= 0] {
            return whole;
        };
        mut h: i64 = 0;
        limit[h < n && byte_of[p +% h] != 91][h +%= 1] {};
        if[h < n] {
            expr head = zt_noun_exact[p, h];
            if[head >= 0] {
                return head;
            };
        };
        // the last `::` before the head: drop the path and try again
        mut cut: i64 = 0 -% 1;
        mut k: i64   = 0;
        limit[k +% 1 < h][k +%= 1] {
            if[byte_of[p +% k] == 58 && byte_of[p +% k +% 1] == 58] {
                set cut = k;
            };
        };
        if[cut < 0] {
            return 0 -% 1;
        };
        set p = p +% cut +% 2;
        set n = n -% cut -% 2;
    };
    return 0 -% 1;
}

export func zork_noun_text[i: i64] return[cstr] {
    return cstr_at[zt_get[G_noun, NOUN_FIELDS, i, NOUN_TEXT]];
}

export func zork_noun_gloss[i: i64] return[i64] {
    return zt_get[G_noun, NOUN_FIELDS, i, NOUN_GLOSS];
}

export func zork_noun_plural[i: i64] return[i64] {
    return zt_get[G_noun, NOUN_FIELDS, i, NOUN_PLURAL];
}

export func zork_noun_count[] return[i64] {
    zt_need[];
    return G_nnoun;
}

export func zork_noun_type[i: i64] return[i64] {
    return zt_get[G_noun, NOUN_FIELDS, i, NOUN_TYPE];
}

// a letter, digit or underscore: the characters that make a word boundary
func idm_word[c: i64] return[i64] {
    if[(c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95] {
        return 1;
    };
    return 0;
}

// does the n-byte pattern at pat match the line at p? `_` in the pattern is a
// space. A pattern that starts or ends with a word character needs a word
// boundary on that side, so `nil` does not match `vanilla`.
func idm_match[line: i64, p: i64, pat: i64, n: i64] return[i64] {
    @unsafe {
        if[n == 0] {
            return 0;
        };
        expr first  = byte_of[pat];
        expr last   = byte_of[pat +% n -% 1];
        mut fc: i64 = first;
        if[fc == 95] {
            set fc = 32;
        };
        mut lc: i64 = last;
        if[lc == 95] {
            set lc = 32;
        };
        if[idm_word[fc] == 1 && p > 0 && idm_word[byte_of[line +% p -% 1]] == 1] {
            return 0;
        };
        if[idm_word[lc] == 1 && byte_of[line +% p +% n] != 0 && idm_word[byte_of[line +% p +% n]] == 1] {
            return 0;
        };
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            mut c: i64 = byte_of[pat +% i];
            if[c == 95] {
                set c = 32;
            };
            if[byte_of[line +% p +% i] != c] {
                return 0;
            };
        };
        return 1;
    };
}

// the first idiom whose pattern occurs in the source line, or -1
export func zork_idm_find[line: i64] return[i64] {
    zt_need[];
    @unsafe {
        if[line == 0] {
            return 0 -% 1;
        };
        mut i: i64 = 0;
        limit[i < G_nidm][i +%= 1] {
            expr pat: cstr = cstr_at[zt_get[G_idm, IDM_FIELDS, i, IDM_PATTERN]];
            expr n         = cstr_len[pat];
            mut p: i64     = 0;
            limit[byte_of[line +% p] != 0][p +%= 1] {
                if[idm_match[line, p, cstr_addr[pat], n] == 1] {
                    return i;
                };
            };
        };
        return 0 -% 1;
    };
}

// ── domains: a library's own code prefix and banner (book 23.21) ────────
// `@zork domain["GFX", "Graphics"]`: codes that start with GFX print
// [Zork][Graphics]. The built-in letters (L P S C D R W K) are not domains.

const DOM_MAX: i64 = 64;
mut G_dom: i64     = 0;
mut G_ndom: i64    = 0;

export func zork_dom_add[prefix_text: cstr, banner_text: cstr] {
    expr prefix = cstr_addr[prefix_text];
    expr banner = cstr_addr[banner_text];
    if[G_dom == 0] {
        fe_perm_begin[];
        set G_dom = fe_alloc[DOM_MAX *% 16];
        fe_perm_end[];
    };
    zt_full[G_ndom, DOM_MAX, "domain"];
    zt_put[G_dom, 2, G_ndom, 0, prefix];
    zt_put[G_dom, 2, G_ndom, 1, banner];
    set G_ndom += 1;
}

// the banner of the longest declared prefix of code, or 0
export func zork_dom_banner[code: i64] return[i64] {
    mut best: i64 = 0;
    mut blen: i64 = 0;
    expr cl       = cstr_len[cstr_at[code]];
    mut i: i64    = 0;
    limit[i < G_ndom][i +%= 1] {
        expr p: cstr = cstr_at[zt_get[G_dom, 2, i, 0]];
        expr pl      = cstr_len[p];
        if[pl > blen && pl <= cl && mem_eq[code, pl, p, pl] == 1] {
            set best = zt_get[G_dom, 2, i, 1];
            set blen = pl;
        };
    };
    return best;
}

// 1 when a domain with this prefix is declared
export func zork_dom_known[prefix: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_ndom][i +%= 1] {
        if[cstr_eq[zt_get[G_dom, 2, i, 0], cstr_at[prefix]] == 1] {
            return 1;
        };
    };
    return 0;
}

// a label shown beside a code in the banner (sigc nit: N008 nit[redundant-bool])
mut G_lab_code: i64 = 0;
mut G_lab_text: i64 = 0;
mut G_nlab: i64     = 0;

export func zork_label_add[code: i64, label: i64] {
    if[G_lab_code == 0] {
        fe_perm_begin[];
        set G_lab_code = fe_alloc[256 *% 8];
        fe_perm_end[];
        set G_lab_text = fe_alloc[256 *% 8];
    };
    if[G_nlab >= 256] {
        return;
    };
    @unsafe {
        set deref[bitcast[G_lab_code +% G_nlab *% 8, rawptr], i64] = code;
        set deref[bitcast[G_lab_text +% G_nlab *% 8, rawptr], i64] = label;
    };
    set G_nlab += 1;
}

export func zork_label[code: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_nlab][i +%= 1] {
        @unsafe {
            if[cstr_eq[deref[bitcast[G_lab_code +% i *% 8, rawptr], i64], cstr_at[code]] == 1] {
                return deref[bitcast[G_lab_text +% i *% 8, rawptr], i64];
            };
        };
    };
    return 0;
}

// ── schemas ─────────────────────────────────────────────────────────────

/*
 * @zork schema[NAME, PART, ...]: the order of a paragraph's messages
 * (zork/nlg/plan zp_schema_apply). One record per schema:
 * [name, count, part 0, part 1, ...], C strings. A schema with a name
 * already known replaces it.
 */
const SCH_MAX: i64       = 64;
const SCH_MAX_PARTS: i64 = 32;

mut G_sch: i64  = 0;
mut G_nsch: i64 = 0;

func zt_word[a: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[a +% i *% 8, rawptr], i64];
    };
}

func zt_word_put[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% i *% 8, rawptr], i64] = v;
    };
}

// register schema name with count parts (an array of C strings, copied)
export func zork_schema_add[name: i64, parts: i64, count: i64] {
    zt_need[];
    if[G_sch == 0] {
        set G_sch = fe_alloc[SCH_MAX *% 8];
    };
    mut c: i64 = count;
    if[c > SCH_MAX_PARTS] {
        set c = SCH_MAX_PARTS;
    };
    expr r = fe_alloc[(c +% 2) *% 8];
    zt_word_put[r, 0, name];
    zt_word_put[r, 1, c];
    mut i: i64 = 0;
    limit[i < c][i +%= 1] {
        zt_word_put[r, i +% 2, zt_word[parts, i]];
    };
    mut j: i64 = 0;
    limit[j < G_nsch][j +%= 1] {
        if[cstr_eq[zt_word[zt_word[G_sch, j], 0], cstr_at[name]] == 1] {
            zt_word_put[G_sch, j, r];
            return;
        };
    };
    zt_full[G_nsch, SCH_MAX, "schema"];
    zt_word_put[G_sch, G_nsch, r];
    set G_nsch += 1;
}

// the schema named by the n bytes at p, or 0: the record above
export func zork_schema_find[p: i64, n: i64] return[i64] {
    zt_need[];
    mut j: i64 = 0;
    limit[j < G_nsch][j +%= 1] {
        expr r  = zt_word[G_sch, j];
        expr nm = zt_word[r, 0];
        if[cstr_len[cstr_at[nm]] == n && mem_eq[nm, n, cstr_at[p], n] == 1] {
            return r;
        };
    };
    return 0;
}

// a schema record's part count and parts
export func zork_schema_count[r: i64] return[i64] {
    return zt_word[r, 1];
}

export func zork_schema_part[r: i64, i: i64] return[i64] {
    return zt_word[r, i +% 2];
}
