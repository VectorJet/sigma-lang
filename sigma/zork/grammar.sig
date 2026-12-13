/*
 * zork/grammar — the template grammar engine (book 23.14).
 *
 * zork_explain[b, code, kind] appends one English sentence about code to the
 * buffer b: kind "why" says what is wrong, "fix" what to do. It is built from
 * the code's templates and the word lexicon (zork/tables,
 * loaded from std/zork/explain.sig and registry/lexicon.reg) and the error context
 * (zork/context). It tries the code's templates in order and uses the first
 * one whose context fields are all set; it returns 0 when the code has none.
 *
 * A reporter may set a reason key: templates with that key are used, and no
 * generic template is a fallback. A code that has reason-keyed templates (a
 * split code) never prints its generic fix: an unkeyed report says nothing
 * rather than advice that may be wrong. Generic why rows still explain the
 * code's general shape.
 *
 * When no template of the code can be filled, and the report named no reason,
 * the engine falls back to the frame defaults: the templates whose code is "*"
 * (std/zork/explain.sig). They are written against the context fields alone,
 * so a code with no prose of its own still gets an explanation once its
 * reporter filled the frame, and a sentence says only what the report knows.
 * A frame that knows nothing yields no row: silence is better than a guess.
 *
 * Template text may write \[, \], \{ and \} for those characters as
 * literals, so a sentence can show Sigma code such as array[u8, 256].
 *
 *   S009 "{symbol} was {&declare:part} without mut, so it cannot {&be} {&reassign:part}."
 *   symbol = x
 *   -> 'x' was declared without mut, so it cannot be reassigned.
 *
 * Slots: {&word}, {&word:pl|past|part|ing|3s}, {symbol}, {expected}, {actual},
 * {what}, {where}, {insert}, {remove}, {callee}, {param}, {verb}, {verb:form},
 * {role}, {choices}, {expected:noun}, {actual:gloss} (a type's @zork noun), {&word@SLOT}
 * (a verb agreeing with SLOT), {a SLOT} and {the SLOT} for SLOT with its article, [optional] groups, and [A][B]
 * alternatives (the first group that can be filled). The first letter is made
 * upper case and the sentence ends with a full stop. In the pirate tone a word
 * with a pirate form uses it (inflected by the regular rules), and the
 * sentence starts with "Arr! ".
 */

// inflected forms (zork/morph)
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    mem_eq,
    range_is,
    from rt
];
use[
    ctx_diag_actual,
    ctx_diag_callee,
    ctx_diag_callee_len,
    ctx_diag_choices,
    ctx_diag_earlier,
    ctx_diag_earlier_code,
    ctx_diag_expected,
    ctx_diag_insert,
    ctx_diag_line,
    ctx_diag_module,
    ctx_diag_module_len,
    ctx_diag_param,
    ctx_diag_param_len,
    ctx_diag_reason,
    ctx_diag_remove,
    ctx_diag_role,
    ctx_diag_suggestion,
    ctx_diag_suggestion_len,
    ctx_diag_symbol,
    ctx_diag_symbol_len,
    ctx_diag_verb,
    ctx_diag_what,
    ctx_diag_where,
    from sigma::zork::context
];
use[
    zork_lex_field,
    zork_lex_find,
    zork_noun_find,
    zork_noun_gloss,
    zork_noun_plural,
    zork_noun_text,
    zork_tpl_code,
    zork_tpl_count,
    zork_tpl_kind,
    zork_tpl_reason,
    zork_tpl_text,
    from sigma::zork::tables
];
use[zork_tone from sigma::zork::tone];
use[zm_vowel, zork_inflect from sigma::zork::morph];

const ZF_BASE: i64 = 0;
const ZF_PL: i64   = 1;
const ZF_PAST: i64 = 2;
const ZF_PART: i64 = 3;
const ZF_ING: i64  = 4;
const ZF_3S: i64   = 5;

// lexicon fields and parts of speech (zork/tables)
const LX_PLURAL: i64     = 2;
const LX_PAST: i64       = 3;
const LX_PARTICIPLE: i64 = 4;
const LX_ING: i64        = 5;
const LX_PRESENT3S: i64  = 6;
const LX_PIRATE: i64     = 7;
const POS_ANY: i64       = 0;
const POS_NOUN: i64      = 1;
const POS_VERB: i64      = 2;

const TONE_PIRATE: i64 = 1;

// `sigc --explain`: a slot no report fills shows its placeholder text, so a
// template can be printed as a worked example
mut G_placeholder: i64 = 0;

// characters
const CH_SPACE: i64     = 32;
const CH_BANG: i64      = 33;
const CH_SQUOTE: i64    = 39;
const CH_DOT: i64       = 46;
const CH_COLON: i64     = 58;
const CH_COMMA: i64     = 44;
const CH_SEMI: i64      = 59;
const CH_AT: i64        = 64;
const CH_QUESTION: i64  = 63;
const CH_AMP: i64       = 38;
const CH_LBRACKET: i64  = 91;
const CH_RBRACKET: i64  = 93;
const CH_LBRACE: i64    = 123;
const CH_RBRACE: i64    = 125;
const CH_BACKSLASH: i64 = 92;

// ── words ───────────────────────────────────────────────────────────────

// the part of speech a form needs: plural is a noun's, the rest a verb's
export func zg_form_pos[form: i64] return[i64] {
    if[form == ZF_BASE] {
        return POS_ANY;
    };
    if[form == ZF_PL] {
        return POS_NOUN;
    };
    return POS_VERB;
}

// the lexicon field holding a form's irregular spelling
export func zg_form_field[form: i64] return[i64] {
    if[form == ZF_PL] {
        return LX_PLURAL;
    };
    if[form == ZF_PAST] {
        return LX_PAST;
    };
    if[form == ZF_PART] {
        return LX_PARTICIPLE;
    };
    if[form == ZF_ING] {
        return LX_ING;
    };
    return LX_PRESENT3S;
}

// the irregular spelling of a form, or 0 when the regular rules apply
// (a participle the lexicon does not list is the past form)
export func zg_irregular[w: i64, form: i64] return[i64] {
    if[form == ZF_BASE] {
        return 0;
    };
    expr s = zork_lex_field[w, zg_form_field[form]];
    if[s == 0 && form == ZF_PART] {
        return zork_lex_field[w, LX_PAST];
    };
    return s;
}

// append the word at p (n bytes) in a form; 0 when the lexicon lacks it
export func zork_word[b: i64, p: i64, n: i64, form: i64] return[i64] {
    expr w = zork_lex_find[p, n, zg_form_pos[form]];
    if[w < 0] {
        return 0;
    };
    if[zork_tone[] == TONE_PIRATE] {
        expr pirate = zork_lex_field[w, LX_PIRATE];
        if[pirate != 0] {
            zork_inflect[b, pirate, cstr_len[cstr_at[pirate]], form];
            return 1;
        };
    };
    expr irregular: cstr = cstr_at[zg_irregular[w, form]];
    if[irregular != null] {
        buf_cstr[b, irregular];
        return 1;
    };
    zork_inflect[b, p, n, form];
    return 1;
}

// ── slots ───────────────────────────────────────────────────────────────

// the form named after the colon of {&word:form}
export func zg_form_named[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "pl"] == 1] {
        return ZF_PL;
    };
    if[range_is[p, n, "past"] == 1] {
        return ZF_PAST;
    };
    if[range_is[p, n, "part"] == 1] {
        return ZF_PART;
    };
    if[range_is[p, n, "ing"] == 1] {
        return ZF_ING;
    };
    if[range_is[p, n, "3s"] == 1] {
        return ZF_3S;
    };
    return ZF_BASE;
}

// append a C string context field; 0 when it is unset
export func zg_text[b: i64, s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    buf_cstr[b, cstr_at[s]];
    return 1;
}

// {a SLOT}: SLOT with the article that agrees with what it produces, or
// none for a plural
export func zg_slot_article[b: i64, p: i64, n: i64] return[i64] {
    expr inner = buf_new[32];
    if[zg_slot[inner, p, n] == 0] {
        return 0;
    };
    // a plural takes no indefinite article: "needs raw bytes"
    if[zg_slot_plural[p, n] != 1] {
        buf_cstr[b, zork_article[buf_data[inner], buf_len[inner]]];
        buf_byte[b, CH_SPACE];
    };
    buf_mem[b, buf_data[inner], buf_len[inner]];
    return 1;
}

// {&word}, {&word:form}, {&word@SLOT} or {&word@SLOT:form}. With @SLOT the
// verb agrees with what SLOT names (book 23.14): "is" for one string, "are"
// for bytes. The form after the colon is then a tense: past, or the present.
export func zg_slot_word[b: i64, p: i64, n: i64] return[i64] {
    expr end       = p +% n;
    mut colon: i64 = p;
    limit[colon < end && byte_of[colon] != CH_COLON][colon +%= 1] {};
    mut at: i64 = p;
    limit[at < colon && byte_of[at] != CH_AT][at +%= 1] {};
    mut form: i64 = ZF_BASE;
    if[colon < end] {
        set form = zg_form_named[colon +% 1, end -% colon -% 1];
    };
    if[at == colon] {
        return zork_word[b, p, colon -% p, form];
    };
    expr plural = zg_slot_plural[at +% 1, colon -% at -% 1];
    if[plural < 0] {
        return 0;
    };
    return zg_agree[b, p, at -% p, form, plural];
}

// the verb at p (n bytes) in a tense (ZF_BASE present, ZF_PAST past),
// agreeing with a plural (1) or singular (0) subject
export func zg_agree[b: i64, p: i64, n: i64, tense: i64, plural: i64] return[i64] {
    if[range_is[p, n, "be"] == 1 && zork_tone[] != TONE_PIRATE] {
        if[tense == ZF_PAST] {
            if[plural == 1] {
                buf_cstr[b, "were"];
            } else {
                buf_cstr[b, "was"];
            };
        } elif[plural == 1] {
            buf_cstr[b, "are"];
        } else {
            buf_cstr[b, "is"];
        };
        return 1;
    };
    if[tense == ZF_PAST] {
        return zork_word[b, p, n, ZF_PAST];
    };
    if[plural == 1] {
        return zork_word[b, p, n, ZF_BASE];
    };
    return zork_word[b, p, n, ZF_3S];
}

// is the slot named by [p, p+n) plural? 1 plural, 0 singular, -1 when it is
// not filled (so the sentence cannot agree with it). Only a type with a
// plural noun is plural; a symbol, a parameter or a callee is one thing.
export func zg_slot_plural[p: i64, n: i64] return[i64] {
    mut m: i64 = 0;
    limit[m < n && byte_of[p +% m] != CH_COLON][m +%= 1] {};
    expr ty = zg_type_field[p, m];
    if[ty != 0] {
        expr i = zork_noun_find[ty];
        if[i >= 0] {
            return zork_noun_plural[i];
        };
        return 0;
    };
    expr probe   = buf_new[32];
    expr keep    = G_filled;
    expr known   = zg_slot[probe, p, m];
    set G_filled = keep;
    if[known == 0] {
        return 0 -% 1;
    };
    return 0;
}

// the type text of {expected} or {actual} at [p, p+n): a C string, or 0
// when the slot is not a type field or the report did not set it
export func zg_type_field[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "expected"] == 1] {
        return ctx_diag_expected[];
    };
    if[range_is[p, n, "actual"] == 1] {
        return ctx_diag_actual[];
    };
    return 0;
}

// {expected:noun}, {actual:gloss}: the type's noun phrase or its gloss from
// @zork noun (std/zork/nouns.sig, or the type's own library); 0 when the
// type has no noun, so a [group] falls back to the type's spelling
export func zg_slot_noun[b: i64, p: i64, n: i64, q: i64, m: i64] return[i64] {
    expr ty = zg_type_field[p, n];
    if[ty == 0] {
        return 0;
    };
    expr i = zork_noun_find[ty];
    if[i < 0] {
        return 0;
    };
    if[range_is[q, m, "noun"] == 1] {
        return zg_text[b, cstr_addr[zork_noun_text[i]]];
    };
    if[range_is[q, m, "gloss"] == 1] {
        return zg_text[b, zork_noun_gloss[i]];
    };
    return 0;
}

// {verb} or {verb:form}: the frame's verb phrase with its first word
// inflected ("fill a buffer" -> "filling a buffer")
export func zg_slot_verb[b: i64, form: i64] return[i64] {
    expr v = ctx_diag_verb[];
    if[v == 0] {
        return 0;
    };
    expr n     = cstr_len[cstr_at[v]];
    mut w: i64 = 0;
    limit[w < n && byte_of[v +% w] != CH_SPACE][w +%= 1] {};
    if[zork_word[b, v, w, form] == 0] {
        // a verb the lexicon does not list follows the regular rules
        zork_inflect[b, v, w, form];
    };
    buf_mem[b, v +% w, n -% w];
    return 1;
}

// a name range in quotes: 'fill'
export func zg_quoted[b: i64, p: i64, n: i64] return[i64] {
    if[p == 0] {
        return 0;
    };
    buf_byte[b, CH_SQUOTE];
    buf_mem[b, p, n];
    buf_byte[b, CH_SQUOTE];
    return 1;
}

// {symbol}: the context symbol in quotes
export func zg_slot_symbol[b: i64] return[i64] {
    expr name = ctx_diag_symbol[];
    if[name == 0] {
        return 0;
    };
    buf_byte[b, CH_SQUOTE];
    buf_mem[b, name, ctx_diag_symbol_len[]];
    buf_byte[b, CH_SQUOTE];
    return 1;
}

// the text a slot shows when there is no report to read a value from
// (`sigc --explain`): what a real report would name
func zg_placeholder[b: i64, p: i64, n: i64] return[i64] {
    if[range_is[p, n, "symbol"] == 1] {
        buf_cstr[b, "'name'"];
        return 1;
    };
    if[range_is[p, n, "expected"] == 1] {
        buf_cstr[b, "i64"];
        return 1;
    };
    if[range_is[p, n, "actual"] == 1] {
        buf_cstr[b, "str"];
        return 1;
    };
    if[range_is[p, n, "suggestion"] == 1] {
        buf_cstr[b, "clamp"];
        return 1;
    };
    if[range_is[p, n, "module"] == 1] {
        buf_cstr[b, "util"];
        return 1;
    };
    if[range_is[p, n, "what"] == 1] {
        buf_cstr[b, "binding"];
        return 1;
    };
    if[range_is[p, n, "where"] == 1] {
        buf_cstr[b, "the function 'f'"];
        return 1;
    };
    if[range_is[p, n, "callee"] == 1] {
        buf_cstr[b, "'fill'"];
        return 1;
    };
    if[range_is[p, n, "param"] == 1] {
        buf_cstr[b, "'dst'"];
        return 1;
    };
    if[range_is[p, n, "verb"] == 1] {
        buf_cstr[b, "fill a buffer"];
        return 1;
    };
    if[range_is[p, n, "role"] == 1] {
        buf_cstr[b, "the buffer to fill"];
        return 1;
    };
    if[range_is[p, n, "choices"] == 1] {
        buf_cstr[b, "'buf' or 'out'"];
        return 1;
    };
    if[range_is[p, n, "line"] == 1] {
        buf_cstr[b, "4"];
        return 1;
    };
    if[range_is[p, n, "earlier"] == 1] {
        buf_cstr[b, "9"];
        return 1;
    };
    if[range_is[p, n, "earlier_code"] == 1] {
        buf_cstr[b, "S005"];
        return 1;
    };
    if[range_is[p, n, "expected:noun"] == 1] {
        buf_cstr[b, "signed 64-bit integer"];
        return 1;
    };
    if[range_is[p, n, "actual:noun"] == 1] {
        buf_cstr[b, "string"];
        return 1;
    };
    if[range_is[p, n, "expected:gloss"] == 1 || range_is[p, n, "actual:gloss"] == 1] {
        buf_cstr[b, "read-only text"];
        return 1;
    };
    if[range_is[p, n, "insert"] == 1] {
        buf_cstr[b, "','"];
        return 1;
    };
    if[range_is[p, n, "remove"] == 1] {
        buf_cstr[b, "';'"];
        return 1;
    };
    return 0;
}

/*
 * append the slot at p (n bytes, without braces); 0 when it cannot be filled.
 * With placeholders on, a slot the context does not set gets its example text.
 * how many context slots the template being realized has filled: its
 * specificity (zg_rows picks the fillable template that says the most)
 */
mut G_filled: i64 = 0;

export func zg_slot[b: i64, p: i64, n: i64] return[i64] {
    if[zg_slot_fill[b, p, n] == 1] {
        // a field counts once: {a X} and {the X} count through X itself
        if[byte_of[p] != CH_AMP && (n < 2 || byte_of[p] != 97 || byte_of[p +% 1] != CH_SPACE) && (n < 4 || range_is[p, 4, "the "] == 0)] {
            set G_filled +%= 1;
        };
        return 1;
    };
    if[G_placeholder == 0] {
        return 0;
    };
    return zg_placeholder[b, p, n];
}

// the slot's value from the report context; 0 when it is not known
export func zg_slot_fill[b: i64, p: i64, n: i64] return[i64] {
    if[n > 2 && byte_of[p] == 97 && byte_of[p +% 1] == CH_SPACE] {
        return zg_slot_article[b, p +% 2, n -% 2];
    };
    if[n > 4 && range_is[p, 4, "the "] == 1] {
        expr inner = buf_new[32];
        if[zg_slot[inner, p +% 4, n -% 4] == 0] {
            return 0;
        };
        buf_cstr[b, "the "];
        buf_mem[b, buf_data[inner], buf_len[inner]];
        return 1;
    };
    if[byte_of[p] == CH_AMP] {
        return zg_slot_word[b, p +% 1, n -% 1];
    };
    // FIELD:form: a type's noun or gloss, or the verb in a form
    mut colon: i64 = 0;
    limit[colon < n && byte_of[p +% colon] != CH_COLON][colon +%= 1] {};
    if[colon < n] {
        if[range_is[p, colon, "verb"] == 1] {
            return zg_slot_verb[b, zg_form_named[p +% colon +% 1, n -% colon -% 1]];
        };
        return zg_slot_noun[b, p, colon, p +% colon +% 1, n -% colon -% 1];
    };
    if[range_is[p, n, "verb"] == 1] {
        return zg_slot_verb[b, ZF_BASE];
    };
    if[range_is[p, n, "role"] == 1] {
        return zg_text[b, ctx_diag_role[]];
    };
    if[range_is[p, n, "choices"] == 1] {
        return zg_text[b, ctx_diag_choices[]];
    };
    if[range_is[p, n, "earlier"] == 1] {
        if[ctx_diag_earlier[] <= 0] {
            return 0;
        };
        buf_int[b, ctx_diag_earlier[]];
        return 1;
    };
    if[range_is[p, n, "earlier_code"] == 1] {
        return zg_text[b, ctx_diag_earlier_code[]];
    };
    if[range_is[p, n, "line"] == 1] {
        if[ctx_diag_line[] <= 0] {
            return 0;
        };
        buf_int[b, ctx_diag_line[]];
        return 1;
    };
    if[range_is[p, n, "callee"] == 1] {
        return zg_quoted[b, ctx_diag_callee[], ctx_diag_callee_len[]];
    };
    if[range_is[p, n, "param"] == 1] {
        return zg_quoted[b, ctx_diag_param[], ctx_diag_param_len[]];
    };
    if[range_is[p, n, "symbol"] == 1] {
        return zg_slot_symbol[b];
    };
    if[range_is[p, n, "expected"] == 1] {
        return zg_text[b, ctx_diag_expected[]];
    };
    if[range_is[p, n, "actual"] == 1] {
        return zg_text[b, ctx_diag_actual[]];
    };
    if[range_is[p, n, "suggestion"] == 1] {
        expr sp = ctx_diag_suggestion[];
        if[sp == 0] {
            return 0;
        };
        buf_mem[b, sp, ctx_diag_suggestion_len[]];
        return 1;
    };
    if[range_is[p, n, "module"] == 1] {
        expr mp = ctx_diag_module[];
        if[mp == 0] {
            return 0;
        };
        buf_mem[b, mp, ctx_diag_module_len[]];
        return 1;
    };
    if[range_is[p, n, "what"] == 1] {
        return zg_text[b, ctx_diag_what[]];
    };
    if[range_is[p, n, "where"] == 1] {
        return zg_text[b, ctx_diag_where[]];
    };
    if[range_is[p, n, "insert"] == 1] {
        return zg_text[b, ctx_diag_insert[]];
    };
    if[range_is[p, n, "remove"] == 1] {
        return zg_text[b, ctx_diag_remove[]];
    };
    return 0;
}

// ── articles ────────────────────────────────────────────────────────────

// do the n bytes at p start with the C string s?
export func zg_starts[p: i64, n: i64, s_text: cstr] return[i64] {
    expr m = cstr_len[s_text];
    if[m > n] {
        return 0;
    };
    // the first letter in either case ("Unit", "unit")
    expr s     = cstr_addr[s_text];
    mut i: i64 = 0;
    limit[i < m][i +%= 1] {
        mut c: i64 = byte_of[p +% i];
        if[i == 0 && c >= 65 && c <= 90] {
            set c +%= 32;
        };
        if[c != byte_of[s +% i]] {
            return 0;
        };
    };
    return 1;
}

// a vowel said like a consonant: "a unit", "a user", "a euro", "a one"
export func zg_consonant_sound[p: i64, n: i64] return[i64] {
    if[zg_starts[p, n, "uni"] == 1 || zg_starts[p, n, "use"] == 1 || zg_starts[p, n, "usu"] == 1 || zg_starts[p, n, "uu"] == 1] {
        return 1;
    };
    if[zg_starts[p, n, "one"] == 1 || zg_starts[p, n, "eu"] == 1] {
        return 1;
    };
    return 0;
}

// is the capitals run at p a word said whole (NUL, RAM: consonant, vowel,
// consonant), not letter by letter (SSA, UTF, FD)?
func zg_said_as_word[p: i64, n: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < n && byte_of[p +% k] >= 65 && byte_of[p +% k] <= 90][k +%= 1] {};
    if[k != 3] {
        return 0;
    };
    expr v = byte_of[p +% 1] +% 32;
    return (zm_vowel[byte_of[p] +% 32] == 0 && zm_vowel[v] == 1 && zm_vowel[byte_of[p +% 2] +% 32] == 0) as i64;
}

// "a" or "an" before the n bytes at p (SimpleNLG's DeterminerAgrHelper,
// simplified): "an" before a vowel sound; a leading quote is skipped
export func zork_article[p: i64, n: i64] return[cstr] {
    mut q: i64 = p;
    mut m: i64 = n;
    if[m > 0 && byte_of[q] == CH_SQUOTE] {
        set q +%= 1;
        set m -%= 1;
    };
    if[m == 0] {
        return "a";
    };
    mut c: i64 = byte_of[q];
    // an acronym (UTF-8, SSA, FD) is read letter by letter: the article
    // follows the first letter's name ("an SSA value", "a UTF-8 string")
    if[m >= 2 && c >= 65 && c <= 90 && byte_of[q +% 1] >= 65 && byte_of[q +% 1] <= 90 && zg_said_as_word[q, m] == 0] {
        if[c == 65 || c == 69 || c == 70 || c == 72 || c == 73 || c == 76 || c == 77 || c == 78 || c == 79 || c == 82 || c == 83 || c == 88] {
            return "an";
        };
        return "a";
    };
    if[c >= 65 && c <= 90] {
        set c +%= 32;
    };
    if[zm_vowel[c] == 0 || zg_consonant_sound[q, m] == 1] {
        return "a";
    };
    return "an";
}

// ── sentences ───────────────────────────────────────────────────────────

// realize the template text [p, e) into b; 0 when a slot outside a [group]
// cannot be filled
export func zg_realize[b: i64, p: i64, e: i64] return[i64] {
    mut q: i64 = p;
    limit[q < e] {
        expr c = byte_of[q];
        // \[ \] \{ \}: the character itself, not syntax
        if[c == CH_BACKSLASH && q +% 1 < e] {
            expr d = byte_of[q +% 1];
            if[d == CH_LBRACKET || d == CH_RBRACKET || d == CH_LBRACE || d == CH_RBRACE] {
                buf_byte[b, d];
                set q +%= 2;
                continue;
            };
        };
        if[c == CH_LBRACKET] {
            set q = zg_groups[b, q, e];
            continue;
        };
        if[c != CH_LBRACE] {
            buf_byte[b, c];
            set q +%= 1;
            continue;
        };
        mut close: i64 = q +% 1;
        limit[close < e && byte_of[close] != CH_RBRACE][close +%= 1] {};
        if[zg_slot[b, q +% 1, close -% q -% 1] == 0] {
            return 0;
        };
        set q = close +% 1;
    };
    return 1;
}

// a run of adjacent [groups] at q: the first that can be filled goes into b,
// none when no group can. Returns the end of the run.
export func zg_groups[b: i64, q0: i64, e: i64] return[i64] {
    mut q: i64      = q0;
    mut chosen: i64 = 0;
    limit[q < e && byte_of[q] == CH_LBRACKET] {
        mut close: i64 = q +% 1;
        limit[close < e && byte_of[close] != CH_RBRACKET] {
            if[byte_of[close] == CH_BACKSLASH] {
                set close +%= 1;
            };
            set close +%= 1;
        };
        if[chosen == 0] {
            expr part = buf_new[64];
            expr keep = G_filled;
            if[zg_realize[part, q +% 1, close] == 1] {
                buf_mem[b, buf_data[part], buf_len[part]];
                set chosen = 1;
            } else {
                set G_filled = keep;
            };
        };
        set q = close +% 1;
    };
    return q;
}

// does code have any reason-keyed template? A split code suppresses its
// generic fix (see above).
export func zork_tpl_split[code: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1 && zork_tpl_reason[i] != 0] {
            return 1;
        };
    };
    return 0;
}

/*
 * append one row of code's `kind` templates to b: 1 when one was written.
 * With a reason key only that key's templates are used; without one, the
 * code's generic templates are tried, except that a split code keeps its
 * generic fix to itself (the reason says which repair applies).
 */
func zg_rows[b: i64, code_text: cstr, kind_text: cstr, reason: i64] return[i64] {
    expr code      = cstr_addr[code_text];
    expr kind      = cstr_addr[kind_text];
    mut split: i64 = 0;
    if[reason == 0] {
        set split = zork_tpl_split[code];
    };
    // every template that can be filled is a candidate; the one that fills the
    // most context slots wins (Inform sorts rules by specificity), and file
    // order breaks a tie, so a template list needs no careful ordering
    mut best: i64   = 0;
    mut best_n: i64 = 0 -% 1;
    mut i: i64      = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], code_text] == 1 && cstr_eq[zork_tpl_kind[i], kind_text] == 1] {
            expr tr         = zork_tpl_reason[i];
            mut chosen: i64 = 0;
            if[reason != 0] {
                if[tr != 0 && cstr_eq[tr, cstr_at[reason]] == 1] {
                    set chosen = 1;
                };
            } elif[tr == 0] {
                set chosen = 1;
            };
            mut allow: i64 = 1;
            if[reason == 0 && split == 1 && cstr_eq[kind, "fix"] == 1] {
                set allow = 0;
            };
            if[chosen == 1 && allow == 1] {
                expr text    = zork_tpl_text[i];
                expr s       = buf_new[128];
                set G_filled = 0;
                if[zg_realize[s, text, text +% cstr_len[cstr_at[text]]] == 1 && buf_len[s] > 0 && G_filled > best_n] {
                    set best   = s;
                    set best_n = G_filled;
                };
            };
        };
    };
    if[best == 0] {
        return 0;
    };
    zork_sentence[b, best, kind_text];
    return 1;
}

/*
 * append the `kind` sentence ("why" or "fix") explaining code to b: 1 when
 * one was written. The code's templates of that kind compete (zg_rows: the
 * fillable one with the most context slots wins); facts and steps come first
 * (zg_facts, zg_steps); when
 * none can be filled and the report named no reason, the frame defaults ("*")
 * explain what the context actually holds.
 */
export func zork_explain[b: i64, code: i64, kind_text: cstr] return[i64] {
    expr kind = cstr_addr[kind_text];
    if[code == 0] {
        return 0;
    };
    expr reason = ctx_diag_reason[];
    if[cstr_eq[kind, "fix"] == 1 && zg_steps[b, code, reason] == 1] {
        return 1;
    };
    if[cstr_eq[kind, "why"] == 1 && zg_facts[b, code, reason] == 1] {
        return 1;
    };
    if[zg_rows[b, cstr_at[code], kind_text, reason] == 1] {
        return 1;
    };
    if[reason != 0] {
        return 0;
    };
    return zg_rows[b, "*", kind_text, 0];
}

/*
 * a fix as a chain of steps (TADS 3's implied actions: "(first taking the
 * key)"). Every `step` template of the code and reason is used, in order; a
 * step whose slots the report did not fill is left out, so the chain holds
 * only what this report knows. One step is a sentence; more are joined:
 * "First A, then B." / "First A, then B, and then C." 1 when written.
 * Reason selection is the same as for rows: with a reason, only its steps.
 */
func zg_steps[b: i64, code: i64, reason: i64] return[i64] {
    expr row   = buf_new[128];
    mut k: i64 = 0;
    mut i: i64 = 0;
    // the steps realized so far (buffers), joined once their number is known
    expr parts = fe_alloc[ZG_MAX_STEPS *% 8];
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1 && cstr_eq[zork_tpl_kind[i], "step"] == 1] {
            expr tr = zork_tpl_reason[i];
            if[(reason == 0 && tr == 0) || (reason != 0 && tr != 0 && cstr_eq[tr, cstr_at[reason]] == 1)] {
                expr text = zork_tpl_text[i];
                expr one  = buf_new[96];
                if[k < ZG_MAX_STEPS && zg_realize[one, text, text +% cstr_len[cstr_at[text]]] == 1 && buf_len[one] > 0] {
                    zg_put[parts +% k *% 8, one];
                    set k +%= 1;
                };
            };
        };
    };
    if[k == 0] {
        return 0;
    };
    mut j: i64 = 0;
    limit[j < k][j +%= 1] {
        expr one = zg_get[parts +% j *% 8];
        if[k > 1 && j == 0] {
            buf_cstr[row, "first "];
        } elif[j == k -% 1 && k > 2] {
            buf_cstr[row, ", and then "];
        } elif[j > 0] {
            buf_cstr[row, ", then "];
        };
        buf_mem[row, buf_data[one], buf_len[one]];
    };
    zork_sentence[b, row, "fix"];
    return 1;
}

const ZG_MAX_STEPS: i64 = 8;

/*
 * the why row as aggregated facts (SimpleNLG's aggregation): every `fact`
 * template of the code and reason that can be filled is a clause, and
 * clauses that open with the same quoted name share it:
 *   'n' is a signed 64-bit integer / 'n' was declared without mut at line 8 /
 *   'n' cannot change
 *   -> 'n' is a signed 64-bit integer, was declared without mut at line 8, and cannot change.
 * Clauses about different names are joined with "; ". 1 when written.
 */
func zg_facts[b: i64, code: i64, reason: i64] return[i64] {
    expr parts = fe_alloc[ZG_MAX_STEPS *% 8];
    mut k: i64 = 0;
    mut i: i64 = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1 && cstr_eq[zork_tpl_kind[i], "fact"] == 1] {
            expr tr = zork_tpl_reason[i];
            if[(reason == 0 && tr == 0) || (reason != 0 && tr != 0 && cstr_eq[tr, cstr_at[reason]] == 1)] {
                expr text = zork_tpl_text[i];
                expr one  = buf_new[96];
                if[k < ZG_MAX_STEPS && zg_realize[one, text, text +% cstr_len[cstr_at[text]]] == 1 && buf_len[one] > 0] {
                    zg_put[parts +% k *% 8, one];
                    set k +%= 1;
                };
            };
        };
    };
    if[k == 0] {
        return 0;
    };
    expr row   = buf_new[160];
    mut j: i64 = 0;
    limit[j < k] {
        // the run of clauses [j, e) that share the subject of clause j
        expr first = zg_get[parts +% j *% 8];
        expr subj  = zg_subject[first];
        mut e: i64 = j +% 1;
        limit[subj > 0 && e < k && zg_subject[zg_get[parts +% e *% 8]] == subj && mem_eq[
            buf_data[first],
            subj,
            cstr_at[buf_data[zg_get[parts +% e *% 8]]],
            subj,
        ] == 1][e +%= 1] {};
        if[j > 0] {
            buf_cstr[row, "; "];
        };
        mut m: i64 = j;
        limit[m < e][m +%= 1] {
            expr one = zg_get[parts +% m *% 8];
            if[m == j] {
                buf_mem[row, buf_data[one], buf_len[one]];
            } else {
                if[m == e -% 1 && e -% j > 2] {
                    buf_cstr[row, ", and "];
                } elif[m == e -% 1] {
                    buf_cstr[row, " and "];
                } else {
                    buf_cstr[row, ", "];
                };
                // the shared subject and its space are dropped
                buf_mem[row, buf_data[one] +% subj +% 1, buf_len[one] -% subj -% 1];
            };
        };
        set j = e;
    };
    zork_sentence[b, row, "why"];
    return 1;
}

// the length of the quoted name a clause opens with ('n' -> 3), when a word
// follows it, or 0
func zg_subject[one: i64] return[i64] {
    expr d = buf_data[one];
    expr n = buf_len[one];
    if[n < 3 || byte_of[d] != CH_SQUOTE] {
        return 0;
    };
    mut e: i64 = 1;
    limit[e < n && byte_of[d +% e] != CH_SQUOTE][e +%= 1] {};
    if[e +% 2 >= n || byte_of[d +% e +% 1] != CH_SPACE] {
        return 0;
    };
    return e +% 1;
}

/*
 * the `= see:` row: what this report shares with an earlier one (ZIL's
 * THIS-IS-IT across turns). The code's own `see` templates, then the "*"
 * ones; reason keys do not apply. 1 when written.
 */
export func zork_explain_see[b: i64, code: i64] return[i64] {
    if[zg_rows[b, cstr_at[code], "see", 0] == 1] {
        return 1;
    };
    return zg_rows[b, "*", "see", 0];
}

/*
 * the discourse pass over one row (ZIL's THIS-IS-IT, Inform's prior named
 * noun): a quoted name said again in a later clause, when it was the last
 * name of the clauses before, becomes "it". Names inside the current clause
 * do not block it, so its subject can come first: "First declare 'buf' with
 * mut, then 'fill' can write into it." A name after a noun stays a name
 * ("the parameter 's'"), and a row is never pronominalized across rows: each
 * row is read, and copied, on its own.
 */
export func zg_pronouns[s: i64] return[i64] {
    expr d          = buf_data[s];
    expr n          = buf_len[s];
    expr out        = buf_new[n +% 8];
    mut prior: i64  = 0; // the last name before the current clause
    mut priorn: i64 = 0;
    mut last: i64   = 0; // the last name so far
    mut lastn: i64  = 0;
    mut i: i64      = 0;
    limit[i < n] {
        expr c = byte_of[d +% i];
        if[c == CH_COMMA || c == CH_SEMI || c == CH_COLON] {
            set prior  = last;
            set priorn = lastn;
        };
        if[c == CH_SQUOTE && (i == 0 || zg_alnum[byte_of[d +% i -% 1]] == 0)] {
            mut e: i64 = i +% 1;
            limit[e < n && byte_of[d +% e] != CH_SQUOTE][e +%= 1] {};
            if[e < n] {
                expr tp = d +% i;
                expr tn = e +% 1 -% i;
                if[prior != 0 && tn == priorn && mem_eq[tp, tn, cstr_at[prior], priorn] == 1 && zg_after_noun[d, i] == 0] {
                    buf_cstr[out, "it"];
                } else {
                    buf_mem[out, tp, tn];
                };
                set last  = tp;
                set lastn = tn;
                set i     = e +% 1;
                continue;
            };
        };
        buf_byte[out, c];
        set i +%= 1;
    };
    return out;
}

func zg_alnum[c: i64] return[i64] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95] {
        return 1;
    };
    return 0;
}

// is the word before position i (one space back) a noun in the lexicon?
func zg_after_noun[d: i64, i: i64] return[i64] {
    if[i < 2 || byte_of[d +% i -% 1] != CH_SPACE] {
        return 0;
    };
    mut w: i64 = i -% 1;
    limit[w > 0 && zg_alnum[byte_of[d +% w -% 1]] == 1][w -%= 1] {};
    if[w == i -% 1] {
        return 0;
    };
    if[zork_lex_find[d +% w, i -% 1 -% w, POS_NOUN] >= 0] {
        return 1;
    };
    return 0;
}

func zg_put[p: i64, v: i64] {
    @unsafe {
        set deref[bitcast[p, rawptr], i64] = v;
    };
}

func zg_get[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

// turn placeholder slots on (`sigc --explain`) or off
export func zork_set_placeholder[on: i64] {
    set G_placeholder = on;
}

// template i realized as a sentence: 1 when it could be written. Used by
// `sigc --explain` to show a code's templates with placeholder slots.
export func zork_tpl_sentence[b: i64, i: i64] return[i64] {
    if[i < 0 || i >= zork_tpl_count[]] {
        return 0;
    };
    expr text = zork_tpl_text[i];
    expr s    = buf_new[128];
    if[zg_realize[s, text, text +% cstr_len[cstr_at[text]]] == 1 && buf_len[s] > 0] {
        zork_sentence[b, s, cstr_at[zork_tpl_kind[i]]];
        return 1;
    };
    return 0;
}

// the realized text s as a sentence: capital, full stop, and in the pirate
// tone an opener before the explanation
export func zork_sentence[b: i64, s0: i64, kind_text: cstr] {
    expr kind = cstr_addr[kind_text];
    if[zork_tone[] == TONE_PIRATE && cstr_eq[kind, "why"] == 1] {
        buf_cstr[b, "Arr! "];
    };
    expr s     = zg_pronouns[s0];
    expr d     = buf_data[s];
    expr n     = buf_len[s];
    expr first = byte_of[d];
    if[first >= 97 && first <= 122] {
        buf_byte[b, first -% 32];
    } else {
        buf_byte[b, first];
    };
    buf_mem[b, d +% 1, n -% 1];
    expr last = byte_of[d +% n -% 1];
    if[last != CH_DOT && last != CH_BANG && last != CH_QUESTION] {
        buf_byte[b, CH_DOT];
    };
}
