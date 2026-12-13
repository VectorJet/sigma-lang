/*
 * features/decl/english — @decl: declarations written in English (book 23.22).
 *
 *   @decl {
 *       Bytes is another name for an owned mutable slice of bytes.
 *       Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
 *       load is a function that takes path (a string), and returns a boolean.
 *   }
 *   @decl "a pure function that takes x (a signed 64-bit integer), and returns a boolean"
 *   func is_small[x: i64] return[bool] { ... }
 *
 * Each sentence is read by sigdecl's grammar (zork/sigdecl/declare), the
 * same English `sigc decl explain` writes. A store, type alias, constant or
 * binding sentence becomes that declaration: sigdecl prints it as Sigma and
 * the parser reads it under the module's source, padded so every node sits
 * on the sentence's line. A function sentence is a spec, not a function: the
 * module must define the function, and its signature must say the same
 * (S112), or the spec names nothing (S113). `@decl "..."` is a spec for the
 * declaration right after it; the name can be left out.
 *
 * Codes: P039 (a sentence sigdecl cannot read), S112, S113.
 */

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    PH_PARSE,
    PH_SEMANTIC,
    TOK_SIZE,
    T_ATNAME,
    T_COLON,
    T_COMMA,
    T_EOF,
    T_IDENT,
    T_LBRACK,
    T_RAWBLOCK,
    T_RBRACK,
    T_STR,
    from defs
];
use[KW_FUNC, KW_RETURN, N_ATTR, N_FUNC, N_STORE, N_TYPEDEF from syntax];
use[SDF_EXPORT, SDF_PUBLIC, SD_FUNC, SD_TYPE from sigma::zork::sigdecl::kinds];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    mem_find,
    from rt
];
use[node_a, node_b, node_kind, node_next, node_set_next from node];
use[as_tok, tok_txt from records];
use[zork_decl, zork_fix, zork_note, zork_ref from sigma::zork::context];
use[zork_noun_add from sigma::zork::tables];
use[zork_report from sigma::zork::zork];
use[sd_flags, sd_kind, sd_name, sd_name_len, sd_set_flags from sigma::zork::sigdecl::model];
use[sd_from_item from sigma::zork::sigdecl::build];
use[sd_explain from sigma::zork::sigdecl::explain];
use[sd_print from sigma::zork::sigdecl::print];
use[
    sd_adjective,
    sd_adjectives_reset,
    sd_condition,
    sd_condition_is_post,
    sd_declare,
    sd_declare_error,
    sd_declare_stop,
    sd_phrase_add,
    sd_phrase_list,
    sd_phrases_reset,
    sd_step,
    from sigma::zork::sigdecl::declare
];
use[lex_count, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[gget_G_last_err, gset_G_last_err, parse_item from sigma::compiler::core::hooks];
use[
    advance,
    cur_kind,
    cur_load,
    cur_tok,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_psrc,
    gget_G_toks,
    from sigma::compiler::infrastructure::parser::cursor
];
use[int_text, line_end, smap_get, smap_new, smap_put from util];

// sigdecl's kinds (zork/sigdecl/kinds)

// ── the specs: function sentences waiting for their function ───────────

const SPEC_MAX: i64 = 256;
mut G_spec: i64     = 0; // [record, src, pos] x SPEC_MAX
mut G_nspec: i64    = 0;
mut G_pend_p: i64   = 0; // @decl "..." waiting for the next item
mut G_pend_n: i64   = 0;
mut G_pend_pos: i64 = 0;
mut G_pend_src: i64 = 0;

func spec_get[i: i64, f: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_spec +% i *% 24 +% f *% 8, rawptr], i64];
    };
}

func spec_add[r: i64, src: i64, pos: i64] {
    if[G_spec == 0] {
        fe_perm_begin[];
        set G_spec = fe_alloc[SPEC_MAX *% 24];
        fe_perm_end[];
    };
    if[G_nspec >= SPEC_MAX] {
        return;
    };
    @unsafe {
        expr at                                   = G_spec +% G_nspec *% 24;
        set deref[bitcast[at, rawptr], i64]       = r;
        set deref[bitcast[at +% 8, rawptr], i64]  = src;
        set deref[bitcast[at +% 16, rawptr], i64] = pos;
    };
    set G_nspec +%= 1;
}

// a new module: no specs, nothing pending
export func decl_reset[] {
    set G_nouns_read = 0;
    sd_phrases_reset[];
    set G_nspec  = 0;
    set G_pend_p = 0;
    sd_adjectives_reset[];
}

// ── the module's nouns, before anything is checked ───────────────────

mut G_nouns_read: i64 = 0;

// the tokens read_nouns scans: the module's, or an import's
mut G_st: i64  = 0;
mut G_snt: i64 = 0;

func tok_kind[i: i64] return[i64] {
    if[i >= G_snt] {
        return T_EOF;
    };
    return as_tok[G_st +% i *% TOK_SIZE].kind;
}

// a C string of token i's text, quotes dropped for a string
func tok_cstr[i: i64] return[i64] {
    expr t     = G_st +% i *% TOK_SIZE;
    mut p: i64 = tok_txt[t];
    mut n: i64 = as_tok[t].len;
    if[n >= 2 && byte_of[p] == '"' as i64] {
        set p +%= 1;
        set n -%= 2;
    };
    expr b = buf_new[32];
    buf_mem[b, p, n];
    return buf_cstr_copy[b];
}

func tok_text_is[i: i64, w_text: cstr] return[i64] {
    expr w     = cstr_addr[w_text];
    expr t     = G_st +% i *% TOK_SIZE;
    expr p     = tok_txt[t];
    expr n     = as_tok[t].len;
    mut j: i64 = 0;
    limit[j < n][j +%= 1] {
        if[byte_of[p +% j] != byte_of[w +% j]] {
            return 0;
        };
    };
    return (byte_of[w +% n] == 0) as i64;
}

/*
 * @zork noun["T", "noun", ...] anywhere in this module, registered now:
 * @decl reads its sentences while the module is parsed, before
 * features/zork/check declares the nouns (it declares them again, the same)
 */
func read_module_nouns[] {
    if[G_nouns_read == 1] {
        return;
    };
    set G_nouns_read = 1;
    set G_st         = gget_G_toks[];
    set G_snt        = gget_G_ntoks[];
    read_nouns[];
}

mut G_dn_memo: i64 = 0; // decl_import_nouns: text address -> its tokens

// an import's source, read when the parser reaches its use (before its
// module is checked): the nouns it declares
export func decl_import_nouns[p: i64, n: i64, ap: i64, an: i64] {
    if[mentions_zork_words[p, n] == 0] {
        return;
    };
    // the same text (a module imported from many places) is lexed once
    if[G_dn_memo == 0] {
        set G_dn_memo = smap_new[];
    };
    expr key = int_text[p];
    expr hit = smap_get[G_dn_memo, key];
    if[hit != 0] {
        @unsafe {
            set G_st  = deref[bitcast[hit, rawptr], i64];
            set G_snt = deref[bitcast[hit +% 8, rawptr], i64];
        };
    } else {
        set G_st  = lex_source[gget_G_psrc[], p, n];
        set G_snt = lex_count[];
        expr rec  = fe_alloc[16];
        @unsafe {
            set deref[bitcast[rec, rawptr], i64]      = G_st;
            set deref[bitcast[rec +% 8, rawptr], i64] = G_snt;
        };
        smap_put[G_dn_memo, key, rec];
    };
    set G_qp = ap;
    set G_qn = an;
    read_nouns[];
    set G_qp = 0;
}

// the importer's name for the module whose nouns are read: "geo" makes
// Vec2 geo::Vec2 (0 for this module's own nouns)
mut G_qp: i64 = 0;
mut G_qn: i64 = 0;

func qualified[ty: i64] return[i64] {
    if[G_qp == 0] {
        return ty;
    };
    expr b = buf_new[48];
    buf_mem[b, G_qp, G_qn];
    buf_cstr[b, "::"];
    buf_cstr[b, cstr_at[ty]];
    return buf_cstr_copy[b];
}

func mentions_zork_words[p: i64, n: i64] return[i64] {
    if[mem_find[p, n, "@zork noun", 10] >= 0 || mem_find[p, n, "@zork fram", 10] >= 0] {
        return 1;
    };
    return 0;
}

// @zork frame["pattern with {p}", ...] [modifiers] func NAME[p: T, ...]
// [return[T]] at token i: the phrase, registered for @decl
func read_frame[i: i64] {
    expr pat       = tok_cstr[i +% 3];
    mut slots: i64 = 0;
    mut q: i64     = pat;
    limit[byte_of[q] != 0][q +%= 1] {
        if[byte_of[q] == '{' as i64] {
            set slots = 1;
        };
    };
    // a verb without slots is a phrase too ("the item is used up")
    // past the frame's ] to `func NAME [`
    mut j: i64     = i +% 3;
    mut depth: i64 = 1;
    limit[j < G_snt && depth > 0][j +%= 1] {
        if[tok_kind[j] == T_LBRACK] {
            set depth +%= 1;
        } elif[tok_kind[j] == T_RBRACK] {
            set depth -%= 1;
        };
    };
    limit[j < G_snt && tok_kind[j] != KW_FUNC && j < i +% 64][j +%= 1] {};
    if[j +% 2 >= G_snt || tok_kind[j] != KW_FUNC || tok_kind[j +% 1] != T_IDENT || tok_kind[j +% 2] != T_LBRACK] {
        return;
    };
    expr callee = qualified[tok_cstr[j +% 1]];
    expr ps     = buf_new[64];
    set j +%= 3;
    set depth      = 1;
    mut first: i64 = 1;
    limit[j < G_snt && depth > 0][j +%= 1] {
        expr k = tok_kind[j];
        if[k == T_LBRACK] {
            set depth +%= 1;
        } elif[k == T_RBRACK] {
            set depth -%= 1;
        } elif[depth == 1 && k == T_IDENT && tok_kind[j +% 1] == T_COLON && (first == 1 || tok_kind[j -% 1] == T_COMMA)] {
            if[buf_len[ps] > 0] {
                buf_byte[ps, 44];
            };
            buf_cstr[ps, cstr_at[tok_cstr[j]]];
            set first = 0;
        };
    };
    mut isbool: i64 = 0;
    if[j +% 2 < G_snt && tok_kind[j] == KW_RETURN && tok_kind[j +% 1] == T_LBRACK] {
        set isbool = 2;
        if[tok_text_is[j +% 2, "bool"] == 1 && tok_kind[j +% 3] == T_RBRACK] {
            set isbool = 1;
        } elif[tok_text_is[j +% 2, "void"] == 1] {
            set isbool = 0;
        };
    };
    sd_phrase_add[pat, callee, buf_cstr_copy[ps], isbool];
}

func read_nouns[] {
    mut i: i64 = 0;
    limit[i +% 3 < G_snt][i +%= 1] {
        if[tok_kind[i] == T_ATNAME && tok_text_is[i, "@zork"] == 1 && tok_kind[i +% 1] == T_IDENT && tok_text_is[i +% 1, "frame"] == 1 && tok_kind[i +% 2] == T_LBRACK && tok_kind[i +% 3] == T_STR] {
            read_frame[i];
        };
    };
    set i = 0;
    limit[i +% 5 < G_snt][i +%= 1] {
        if[tok_kind[i] == T_ATNAME && tok_text_is[i, "@zork"] == 1 && tok_kind[i +% 1] == T_IDENT && tok_text_is[i +% 1, "noun"] == 1 && tok_kind[i +% 2] == T_LBRACK && tok_kind[i +% 3] == T_STR && tok_kind[i +% 4] == T_COMMA && tok_kind[i +% 5] == T_STR] {
            mut plural: i64 = 0;
            mut j: i64      = i +% 6;
            limit[j < G_snt && tok_kind[j] != T_RBRACK][j +%= 1] {
                if[tok_kind[j] == T_IDENT && tok_text_is[j, "plural"] == 1] {
                    set plural = 1;
                };
            };
            mut gloss: i64 = 0;
            if[tok_kind[i +% 6] == T_COMMA && tok_kind[i +% 7] == T_STR] {
                set gloss = tok_cstr[i +% 7];
                if[byte_of[gloss] == 0] {
                    set gloss = 0;
                };
            };
            zork_noun_add[qualified[tok_cstr[i +% 3]], tok_cstr[i +% 5], gloss, plural];
        };
    };
}

// ── positions ─────────────────────────────────────────────────────────

// the position (line << 24 | column) of byte k of a raw body whose { is at
// position open_pos
func body_pos[body: i64, k: i64, open_pos: i64] return[i64] {
    mut line: i64 = open_pos >> 24;
    mut col: i64  = (open_pos & 16777215) +% 1;
    mut i: i64    = 0;
    limit[i < k][i +%= 1] {
        if[byte_of[body +% i] == '\n' as i64] {
            set line +%= 1;
            set col = 0;
        };
        set col +%= 1;
    };
    return (line << 24) | col;
}

// ── reading one sentence ──────────────────────────────────────────────

func p039[msg_text: cstr, src: i64, pos: i64] {
    zork_ref["23.22"];
    zork_report[PH_PARSE, "P039", msg_text, src, pos];
}

// the position of byte q of a sentence that starts at p, position pos (on
// one line unless the sentence wraps)
func pos_in[p: i64, q: i64, pos: i64] return[i64] {
    mut line: i64 = pos >> 24;
    mut col: i64  = pos & 16777215;
    mut i: i64    = p;
    limit[i < q][i +%= 1] {
        if[byte_of[i] == '\n' as i64] {
            set line +%= 1;
            set col = 0;
        };
        set col +%= 1;
    };
    return (line << 24) | col;
}

// the sentence [p, n) as a sigdecl record, or 0 after P039 at the word
// where it stopped making sense
func read_sentence[p: i64, n: i64, src: i64, pos0: i64] return[i64] {
    expr r       = sd_declare[p, n];
    mut pos: i64 = pos0;
    if[r == 0 && sd_declare_stop[] != 0] {
        set pos = pos_in[p, sd_declare_stop[], pos0];
    };
    if[r == 0] {
        expr b = buf_new[128];
        buf_cstr[b, "@decl cannot read this sentence: "];
        buf_cstr[b, sd_declare_error[]];
        zork_fix["write it the way `sigc decl explain` writes a declaration, e.g. 'P is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).'"];
        p039[cstr_at[buf_cstr_copy[b]], src, pos];
        return 0;
    };
    if[sd_kind[r] == SD_TYPE] {
        zork_fix["name it: 'T is another name for ...'"];
        p039["a @decl sentence must declare a name; this one only describes a type", src, pos];
        return 0;
    };
    return r;
}

// parse the Sigma sigdecl prints for r as items of this module, placed at
// pos; returns the items (chained) or 0
func lower_items[r: i64, pos: i64] return[i64] {
    expr t = buf_new[256];
    sd_print[t, r];
    return lower_text[buf_data[t], buf_len[t], pos];
}

// parse the Sigma text [tp, tn) as items of this module, every token on the
// line of pos
func lower_text[tp: i64, tn: i64, pos: i64] return[i64] {
    expr b = buf_new[256];
    // pad: the lexer then puts every token on the sentence's line
    mut i: i64 = 1;
    limit[i < (pos >> 24)][i +%= 1] {
        buf_byte[b, 10];
    };
    set i = 1;
    limit[i < (pos & 16777215)][i +%= 1] {
        buf_byte[b, 32];
    };
    buf_mem[b, tp, tn];
    expr sid     = gget_G_psrc[];
    expr toks    = lex_source[sid, buf_data[b], buf_len[b]];
    expr nt      = lex_count[];
    expr s_toks  = gget_G_toks[];
    expr s_ntoks = gget_G_ntoks[];
    expr s_pos   = gget_G_pos[];
    expr s_err   = gget_G_last_err[];
    cur_load[toks, nt, 0];
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[cur_kind[] != T_EOF] {
        expr before = gget_G_pos[];
        expr it     = parse_item[];
        if[it != 0] {
            if[tail == 0] {
                set head = it;
            } else {
                node_set_next[tail, it];
            };
            set tail = it;
            limit[node_next[tail] != 0] {
                set tail = node_next[tail];
            };
        };
        if[gget_G_pos[] == before] {
            advance[];
        };
    };
    cur_load[s_toks, s_ntoks, s_pos];
    gset_G_last_err[s_err];
    return head;
}

// append the items to the list ending at tail: the new tail
func chain[tail: i64, items: i64] return[i64] {
    if[items == 0] {
        return tail;
    };
    if[tail != 0] {
        node_set_next[tail, items];
    };
    mut t: i64 = items;
    limit[node_next[t] != 0] {
        set t = node_next[t];
    };
    return t;
}

// P039 for a definition or condition sigdecl stopped reading
func p039_at[p: i64, pos0: i64, src: i64] {
    p039_fix[
        p,
        pos0,
        src,
        "a definition reads 'a number is even if it mod 2 is 0'; a condition 'x is at least 1 and y is even'",
    ];
}

func p039_fix[p: i64, pos0: i64, src: i64, fix_text: cstr] {
    mut pos: i64 = pos0;
    if[sd_declare_stop[] != 0] {
        set pos = pos_in[p, sd_declare_stop[], pos0];
    };
    expr b = buf_new[128];
    buf_cstr[b, "@decl cannot read this sentence: "];
    buf_cstr[b, sd_declare_error[]];
    zork_fix[fix_text];
    p039[cstr_at[buf_cstr_copy[b]], src, pos];
}

// ── @decl { sentences } ───────────────────────────────────────────────

// is byte k of [p, n) the end of a sentence: a '.' before space or the end,
// not between digits
func sentence_end[p: i64, n: i64, k: i64] return[i64] {
    if[byte_of[p +% k] != '.' as i64] {
        return 0;
    };
    if[k +% 1 >= n] {
        return 1;
    };
    expr c = byte_of[p +% k +% 1];
    return (c == 32 || c == 10 || c == 9 || c == 13) as i64;
}

/*
 * at @decl followed by its raw body: read every sentence, return the
 * declarations they make (chained), or 0. Function sentences are kept as
 * specs for decl_finish.
 */
export func decl_block[] return[i64] {
    read_module_nouns[];
    advance[]; // @decl
    expr t = cur_tok[];
    if[cur_kind[] != T_RAWBLOCK] {
        return 0;
    };
    advance[];
    expr body     = tok_txt[t];
    expr n        = as_tok[t].len;
    expr open_pos = tok_pos[t];
    expr src      = gget_G_psrc[];
    mut head: i64 = 0;
    mut tail: i64 = 0;
    mut k: i64    = 0;
    limit[k < n] {
        // skip space and // comments to the sentence
        limit[k < n && (byte_of[body +% k] == ' ' as i64 || byte_of[body +% k] == '\n' as i64 || byte_of[body +% k] == '\t' as i64 || byte_of[body +% k] == '\r' as i64)][k +%= 1] {};
        if[k +% 1 < n && byte_of[body +% k] == '/' as i64 && byte_of[body +% k +% 1] == '/' as i64] {
            limit[k < n && byte_of[body +% k] != '\n' as i64][k +%= 1] {};
            continue;
        };
        if[k >= n] {
            break;
        };
        expr s       = k;
        mut inq: i64 = 0;
        limit[k < n && (inq == 1 || sentence_end[body, n, k] == 0)][k +%= 1] {
            if[byte_of[body +% k] == '"' as i64] {
                set inq = 1 -% inq;
            };
        };
        expr pos = body_pos[body, s, open_pos];
        set k +%= 1;
        // a definition: "a number is even rather than odd if ..."
        expr ab = buf_new[256];
        expr ad = sd_adjective[body +% s, k -% 1 -% s, ab];
        if[ad != 0] {
            if[ad < 0] {
                p039_at[body +% s, pos, src];
                continue;
            };
            expr fs  = lower_text[buf_data[ab], buf_len[ab], pos];
            set tail = chain[tail, fs];
            if[head == 0] {
                set head = fs;
            };
            continue;
        };
        expr r = read_sentence[body +% s, k -% 1 -% s, src, pos];
        if[r == 0] {
            continue;
        };
        if[sd_kind[r] == SD_FUNC] {
            spec_add[r, src, pos];
            continue;
        };
        expr items = lower_items[r, pos];
        set tail   = chain[tail, items];
        if[head == 0] {
            set head = items;
        };
    };
    return head;
}

// ── @decl test { Scenario / Given / When / Then } (Gherkin) ───────────

// is the line [p, n) led by the word w (any case), then a space or ':'?
func line_word[p: i64, n: i64, w_text: cstr] return[i64] {
    expr w     = cstr_addr[w_text];
    mut i: i64 = 0;
    limit[byte_of[w +% i] != 0][i +%= 1] {
        if[i >= n] {
            return 0;
        };
        mut c: i64 = byte_of[p +% i];
        if[c >= 65 && c <= 90] {
            set c +%= 32;
        };
        if[c != byte_of[w +% i]] {
            return 0;
        };
    };
    if[i < n && byte_of[p +% i] != ' ' as i64 && byte_of[p +% i] != ':' as i64 && byte_of[p +% i] != '\t' as i64] {
        return 0;
    };
    return i;
}

// pad b with newlines to line `line` (b is on line sc.line), then spaces to col
func pad_to[b: i64, sc: ptr[scenario_text], pos: i64] {
    limit[sc.line < (pos >> 24)] {
        buf_byte[b, '\n' as i64];
        set sc.line += 1;
    };
    buf_byte[b, ' ' as i64];
}

/*
 * @decl test { scenarios }: each "Scenario: NAME" and its Given / When /
 * Then steps become an @test function, laid out on the scenario's own
 * lines so diagnostics point at the source. -> the functions, a list
 */
export func decl_tests[] return[i64] {
    read_module_nouns[];
    advance[]; // @decl
    expr keyword = cur_tok[];
    advance[]; // test
    if[range_is_cs[tok_txt[keyword], as_tok[keyword].len, "test"] == 0] {
        zork_fix["write @decl { sentences } or @decl test { scenarios }"];
        p039[
            "@decl takes a block of sentences, or `test` and a block of scenarios",
            gget_G_psrc[],
            tok_pos[keyword],
        ];
    };
    expr t = cur_tok[];
    if[cur_kind[] != T_RAWBLOCK] {
        return 0;
    };
    advance[];
    expr sc     = as_scenario[fe_alloc[sizeof[scenario_text] as i64]];
    expr body   = tok_txt[t];
    expr n      = as_tok[t].len;
    mut at: i64 = 0;
    limit[at <= n] {
        expr eol = line_end[body, n, at];
        dt_line[sc, body, at, eol, tok_pos[t]];
        if[eol >= n] {
            break;
        };
        set at = eol +% 1;
    };
    dt_end_scenario[sc];
    return sc.head;
}

// Gherkin step kinds, as sd_step takes them
const STEP_GIVEN: i64 = 1;
const STEP_WHEN: i64  = 2;
const STEP_THEN: i64  = 3;
// the scenario @decl test is turning into an @test function
store scenario_text {
    mut text:  i64; // buf: its @test source so far (0: no scenario yet)
    mut line:  i64; // the line text ends on
    mut kind:  i64; // the last step's STEP_* (And and But continue it)
    mut given: i64; // 1: a Given step was read
    mut bad:   i64; // 1: a step was reported: the scenario is dropped
    mut head:  i64; // the @test functions made so far
    mut tail:  i64;
}

func as_scenario[h: i64] return[ptr[scenario_text]] {
    @unsafe {
        return bitcast[h, ptr[scenario_text]];
    };
}

// one line of the block, body[at..eol), open_pos the block's position
func dt_line[sc: ptr[scenario_text], body: i64, at: i64, eol: i64, open_pos: i64] {
    mut s: i64 = at;
    limit[s < eol && is_blank[byte_at[body, s]]][s +%= 1] {};
    mut e: i64 = eol;
    limit[e > s && (is_blank[byte_at[body, e -% 1]] || byte_at[body, e -% 1] == '\r' as i64)][e -%= 1] {};
    if[e > s && byte_at[body, e -% 1] == '.' as i64] {
        set e -%= 1;
    };
    expr line = body +% s;
    expr len  = e -% s;
    expr pos  = body_pos[body, s, open_pos];
    if[dt_is_skipped[line, len]] {
        return;
    };
    expr title = line_word[line, len, "scenario"];
    if[title > 0] {
        dt_start_scenario[sc, line, len, title, pos];
        return;
    };
    dt_step[sc, line, len, pos];
}

func is_blank[c: i64] return[bool] {
    return c == ' ' as i64 || c == '\t' as i64;
}

// empty, a comment (# or //) or the Feature line
func dt_is_skipped[line: i64, len: i64] return[bool] {
    if[len == 0 || byte_of[line] == '#' as i64] {
        return true;
    };
    if[len > 1 && byte_of[line] == '/' as i64 && byte_at[line, 1] == '/' as i64] {
        return true;
    };
    return line_word[line, len, "feature"] > 0;
}

// the scenario being built, if any, is closed and (unless bad) lowered
func dt_end_scenario[sc: ptr[scenario_text]] {
    if[sc.text == 0] {
        return;
    };
    buf_cstr[sc.text, " }"];
    if[sc.bad == 1] {
        return;
    };
    expr items  = lower_text[buf_data[sc.text], buf_len[sc.text], 0];
    set sc.tail = chain[sc.tail, items];
    if[sc.head == 0] {
        set sc.head = items;
    };
}

// "Scenario: NAME" (the word ends at `title`): @test["NAME"] { opens
func dt_start_scenario[sc: ptr[scenario_text], line: i64, len: i64, title: i64, pos: i64] {
    dt_end_scenario[sc];
    set sc.text  = buf_new[512];
    set sc.bad   = 0;
    set sc.given = 0;
    set sc.kind  = 0;
    set sc.line  = 1;
    pad_to[sc.text, sc, pos];
    buf_cstr[sc.text, "@test[\""];
    mut q: i64 = title;
    limit[q < len && (byte_at[line, q] == ':' as i64 || byte_at[line, q] == ' ' as i64)][q +%= 1] {};
    limit[q < len][q +%= 1] {
        expr c = byte_at[line, q];
        if[c == '"' as i64 || c == '\\' as i64] {
            buf_byte[sc.text, '\\' as i64];
        };
        buf_byte[sc.text, c];
    };
    buf_cstr[sc.text, "\"] {"];
}

// the length of a step line's leading Given / When / Then / And / But
// (0: none); Given, When and Then set sc.kind
func dt_step_word[sc: ptr[scenario_text], line: i64, len: i64] return[i64] {
    if[line_word[line, len, "given"] > 0] {
        set sc.kind = STEP_GIVEN;
        return 5;
    };
    if[line_word[line, len, "when"] > 0] {
        set sc.kind = STEP_WHEN;
        return 4;
    };
    if[line_word[line, len, "then"] > 0] {
        set sc.kind = STEP_THEN;
        return 4;
    };
    if[line_word[line, len, "and"] > 0 || line_word[line, len, "but"] > 0] {
        return 3;
    };
    return 0;
}

// a step line: its phrase becomes a call in the scenario's @test
func dt_step[sc: ptr[scenario_text], line: i64, len: i64, pos: i64] {
    expr src      = gget_G_psrc[];
    expr word_len = dt_step_word[sc, line, len];
    if[word_len == 0 || sc.kind == 0 || sc.text == 0] {
        zork_fix["start a scenario with 'Scenario: NAME', then lines that start with Given, When, Then, And or But"];
        p039["@decl test reads Scenario lines and Given / When / Then steps", src, pos];
        set sc.bad = 1;
        return;
    };
    // after the first Given, a further Given sets things up as a When does
    mut kind: i64 = sc.kind;
    if[kind == STEP_GIVEN && sc.given == 1] {
        set kind = STEP_WHEN;
    };
    mut at: i64 = word_len;
    limit[at < len && byte_at[line, at] == ' ' as i64][at +%= 1] {};
    expr phrase = line +% at;
    expr call   = buf_new[160];
    if[sd_step[phrase, len -% at, kind, call] == 1] {
        if[sc.kind == STEP_GIVEN] {
            set sc.given = 1;
        };
        pad_to[sc.text, sc, pos];
        buf_mem[sc.text, buf_data[call], buf_len[call]];
        return;
    };
    dt_report_step[sc.kind, line, phrase, pos, src];
    set sc.bad = 1;
}

// a step no function's phrase matches
func dt_report_step[kind: i64, line: i64, phrase: i64, pos: i64, src: i64] {
    if[kind != STEP_THEN && sd_phrase_list[] != 0] {
        expr nb = buf_new[160];
        buf_cstr[nb, "the phrases here: "];
        buf_cstr[nb, cstr_at[sd_phrase_list[]]];
        zork_note[cstr_at[buf_cstr_copy[nb]]];
    };
    expr at = pos_in[line, phrase, pos];
    if[kind == STEP_THEN] {
        p039_at[phrase, at, src];
        return;
    };
    p039_fix[
        phrase,
        at,
        src,
        "write the step as a function's @zork frame phrase, or give a function that phrase",
    ];
}

// ── @decl "sentence" before a declaration ─────────────────────────────

export func decl_attr[] return[i64] {
    read_module_nouns[];
    advance[]; // @decl
    expr t     = cur_tok[];
    mut p: i64 = tok_txt[t];
    mut n: i64 = as_tok[t].len;
    if[n >= 2 && byte_of[p] == '"' as i64] {
        set p +%= 1;
        set n -%= 2;
    };
    set G_pend_p   = p;
    set G_pend_n   = n;
    set G_pend_pos = tok_pos[t] +% 1;
    set G_pend_src = gget_G_psrc[];
    advance[];
    // a declaration of the next item is a spec; otherwise a condition on
    // its parameters is a precondition: pre[...]
    expr r = sd_declare[G_pend_p, G_pend_n];
    if[r != 0 && sd_kind[r] != SD_TYPE] {
        return 0;
    };
    expr cond = buf_new[128];
    if[sd_condition[G_pend_p, G_pend_n, cond] == 1] {
        // naming the result (or an old value) makes it a postcondition
        expr cb = buf_new[160];
        if[sd_condition_is_post[] == 1] {
            buf_cstr[cb, "post["];
        } else {
            buf_cstr[cb, "pre["];
        };
        buf_mem[cb, buf_data[cond], buf_len[cond]];
        buf_byte[cb, 93];
        set G_pend_p = 0;
        return lower_text[buf_data[cb], buf_len[cb], G_pend_pos];
    };
    if[r == 0 && looks_like_condition[G_pend_p, G_pend_n] == 1] {
        // "n is evn": a condition, so its own error says more
        if[sd_condition[G_pend_p, G_pend_n, buf_new[64]] == 0] {
            p039_at[G_pend_p, G_pend_pos, G_pend_src];
        };
        set G_pend_p = 0;
    };
    return 0;
}

// "NAME is WORD" where WORD is no article: a condition, not a declaration
func looks_like_condition[p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n && byte_of[p +% i] != ' ' as i64][i +%= 1] {};
    if[i +% 4 >= n || byte_of[p +% i +% 1] != 'i' as i64 || byte_of[p +% i +% 2] != 's' as i64 || byte_of[p +% i +% 3] != ' ' as i64] {
        return 0;
    };
    expr w    = p +% i +% 4;
    expr rest = n -% i -% 4;
    if[starts_word[w, rest, "a"] == 1 || starts_word[w, rest, "an"] == 1 || starts_word[w, rest, "another"] == 1 || starts_word[w, rest, "the"] == 1] {
        return 0;
    };
    return 1;
}

func range_is_cs[p: i64, n: i64, w_text: cstr] return[i64] {
    expr w     = cstr_addr[w_text];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[byte_of[p +% i] != byte_of[w +% i]] {
            return 0;
        };
    };
    return (byte_of[w +% n] == 0) as i64;
}

func starts_word[p: i64, n: i64, w_text: cstr] return[i64] {
    expr w     = cstr_addr[w_text];
    mut i: i64 = 0;
    limit[byte_of[w +% i] != 0][i +%= 1] {
        if[i >= n || byte_of[p +% i] != byte_of[w +% i]] {
            return 0;
        };
    };
    return (i == n || byte_of[p +% i] == ' ' as i64) as i64;
}

// the declaration after @decl "...": check it against the sentence
export func decl_attach[item: i64] {
    if[G_pend_p == 0 || item == 0 || node_kind[item] == N_ATTR] {
        return;
    };
    expr p       = G_pend_p;
    expr n       = G_pend_n;
    set G_pend_p = 0;
    mut r: i64   = sd_declare[p, n];
    if[r == 0 && item_has_name[item] == 1] {
        // the name may be left out: "a pure function that takes ..."
        expr b = buf_new[128];
        buf_mem[b, node_a[item], node_b[item]];
        buf_cstr[b, " is "];
        buf_mem[b, p, n];
        set r = sd_declare[buf_data[b], buf_len[b]];
    };
    if[r == 0] {
        read_sentence[p, n, G_pend_src, G_pend_pos];
        return;
    };
    if[sd_kind[r] == SD_TYPE] {
        read_sentence[p, n, G_pend_src, G_pend_pos];
        return;
    };
    spec_check[r, item, G_pend_src, G_pend_pos];
}

func item_has_name[item: i64] return[i64] {
    expr k = node_kind[item];
    return (k == N_FUNC || k == N_STORE || k == N_TYPEDEF) as i64;
}

// ── checking a spec ───────────────────────────────────────────────────

// Sigma for r, visibility left out (a spec says what, not who sees it)
func spec_text[r: i64] return[i64] {
    sd_set_flags[r, sd_flags[r] & (0 -% 1 -% SDF_PUBLIC -% SDF_EXPORT)];
    expr b = buf_new[128];
    sd_print[b, r];
    return buf_cstr_copy[b];
}

func cstr_same[a: i64, b: i64] return[i64] {
    mut i: i64 = 0;
    limit[byte_of[a +% i] == byte_of[b +% i]][i +%= 1] {
        if[byte_of[a +% i] == 0] {
            return 1;
        };
    };
    return 0;
}

// S112 when the declaration does not say what the sentence says
func spec_check[r: i64, item: i64, src: i64, pos: i64] {
    expr d = sd_from_item[item];
    if[d == 0] {
        zork_ref["23.22"];
        zork_report[
            PH_SEMANTIC,
            "S112",
            "@decl describes a declaration sigdecl cannot read here",
            src,
            pos,
        ];
        return;
    };
    expr want: cstr = cstr_at[spec_text[r]];
    expr got: cstr  = cstr_at[spec_text[d]];
    if[cstr_same[cstr_addr[want], cstr_addr[got]] == 1] {
        return;
    };
    expr eb = buf_new[160];
    sd_explain[eb, d];
    zork_decl[buf_cstr_copy[eb]];
    expr nb = buf_new[256];
    buf_cstr[nb, "the sentence says `"];
    buf_cstr[nb, want];
    buf_cstr[nb, "`, the code says `"];
    buf_cstr[nb, got];
    buf_cstr[nb, "`"];
    zork_note[cstr_at[buf_cstr_copy[nb]]];
    zork_fix["change the code or the sentence so they agree"];
    expr m = buf_new[96];
    buf_cstr[m, "the @decl sentence and the declaration of '"];
    buf_mem[m, sd_name[d], sd_name_len[d]];
    buf_cstr[m, "' disagree"];
    zork_ref["23.22"];
    zork_report[PH_SEMANTIC, "S112", cstr_at[buf_cstr_copy[m]], src, pos];
}

// after the module is parsed: every function spec of a @decl block against
// the function of its name (S112), or S113 when there is none
export func decl_finish[items: i64] {
    mut i: i64 = 0;
    limit[i < G_nspec][i +%= 1] {
        expr r       = spec_get[i, 0];
        mut it: i64  = items;
        mut hit: i64 = 0;
        limit[it != 0 && hit == 0] {
            if[node_kind[it] == N_FUNC && node_b[it] == sd_name_len[r] && name_is[it, r] == 1] {
                set hit = it;
            };
            set it = node_next[it];
        };
        if[hit != 0] {
            spec_check[r, hit, spec_get[i, 1], spec_get[i, 2]];
        } else {
            expr m = buf_new[96];
            buf_cstr[m, "@decl describes the function '"];
            buf_mem[m, sd_name[r], sd_name_len[r]];
            buf_cstr[m, "', but this module never defines it"];
            expr fb = buf_new[160];
            buf_cstr[fb, "define it: "];
            sd_print[fb, r];
            zork_fix[cstr_at[buf_cstr_copy[fb]]];
            zork_ref["23.22"];
            zork_report[PH_SEMANTIC, "S113", cstr_at[buf_cstr_copy[m]], spec_get[i, 1], spec_get[i, 2]];
        };
    };
    set G_nspec = 0;
}

func name_is[it: i64, r: i64] return[i64] {
    mut j: i64 = 0;
    limit[j < node_b[it]][j +%= 1] {
        if[byte_of[node_a[it] +% j] != byte_of[sd_name[r] +% j]] {
            return 0;
        };
    };
    return 1;
}
