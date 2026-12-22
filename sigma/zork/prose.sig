/*
 * zork/prose — a report's sentences as one paragraph (book 23.12.1).
 *
 *   The binding 'x' was declared without mut, so it cannot change. Declare it
 *   with mut if it needs to change.
 *
 * -Z zork-prose, or `[zork] prose = true` in SIGMA.toml, prints this under the
 * snippet in place of the why, fix and see rows. The sentences are the same;
 * the "diag" schema (std/zork/schemas.sig) orders them, and the discourse
 * pass (zork/grammar: zg_refer) runs across them, so a name said in one
 * sentence can be "it" in the next. The rows are the default: each can be
 * read, and copied, on its own.
 */

use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_cstr_of,
    mem_eq,
    range_is,
    from rt
];
use[zork_noun_find, zork_noun_text from sigma::zork::tables];
use[zg_refer from sigma::zork::grammar];
use[zp_add, zp_realise, zp_rel, zp_schema_apply, zp_schema_find, zp_sentences, zp_tag from sigma::zork::nlg::plan];

const R_PARA: i64 = 18;

const PROSE_UNSET: i64 = 0;
const PROSE_ON: i64    = 1;
const PROSE_OFF: i64   = 2;

mut G_prose: i64 = 0;

// the command line's choice (-Z zork-prose, -Z zork-prose=off)
export func zork_set_prose[on: i64] {
    if[on == 1] {
        set G_prose = PROSE_ON;
    } else {
        set G_prose = PROSE_OFF;
    };
}

// the project's choice (SIGMA.toml), which the command line overrides
export func zork_prose_default[on: i64] {
    if[G_prose == PROSE_UNSET && on == 1] {
        set G_prose = PROSE_ON;
    };
}

export func zork_prose_on[] return[i64] {
    return (G_prose == PROSE_ON) as i64;
}

func add[para: i64, text: i64, tag_text: cstr] {
    if[text == 0 || cstr_len[cstr_at[text]] == 0] {
        return;
    };
    zp_add[para, zp_tag[zp_sentences[text, cstr_len[cstr_at[text]]], cstr_addr[tag_text], cstr_len[tag_text]]];
}

// where the first s_text is in the C string text, or -1
func find[text: i64, s_text: cstr] return[i64] {
    expr n     = cstr_len[cstr_at[text]];
    expr m     = cstr_len[s_text];
    mut i: i64 = 0;
    limit[i +% m <= n][i +%= 1] {
        if[mem_eq[text +% i, m, s_text, m] == 1] {
            return i;
        };
    };
    return 0 -% 1;
}

/*
 * the construct a report is in, as a clause:
 *
 *   the assignment in the function 'main'   This assignment is in the ...
 *   an argument of the call to 'f' in ...   This is an argument of the ...
 *   the initializer of 'y' in ...           This is in the initializer of ...
 *   the function 'main'                     This is in the function 'main'
 */
func put_where[b: i64, where: i64] {
    expr n = cstr_len[cstr_at[where]];
    if[range_is[where, 2, "a "] == 1 || range_is[where, 3, "an "] == 1] {
        buf_cstr[b, "This is "];
        buf_mem[b, where, n];
        return;
    };
    expr at = find[where, " in "];
    if[at > 4 && range_is[where, 4, "the "] == 1] {
        // a bare noun ("the return value"), with no name or "of" of its own
        expr oat   = find[where, " of "];
        expr named = find[where, "'"];
        if[(oat < 0 || oat > at) && (named < 0 || named > at)] {
            buf_cstr[b, "This "];
            buf_mem[b, where +% 4, at -% 4];
            buf_cstr[b, " is"];
            buf_mem[b, where +% at, n -% at];
            return;
        };
    };
    buf_cstr[b, "This is in "];
    buf_mem[b, where, n];
}

// can the paragraph carry this because row? It can when the row has the shape
// "x is TYPE because of line N: source"; any other stays a row.
export func zork_prose_takes[because: i64] return[i64] {
    if[because == 0] {
        return 0;
    };
    expr isat = find[because, " is "];
    return (isat >= 1 && find[because, " because of line "] >= isat +% 5) as i64;
}

func is_wordy[c: i64] return[i64] {
    return ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95) as i64;
}

// where the word or phrase s_text ends in text, or -1 ("signed" is not in
// "unsigned", nor "line 1" in "line 12"); stop 1: only at a sentence's end
func find_phrase[text: i64, s_text: cstr, stop: i64] return[i64] {
    expr m      = cstr_len[s_text];
    mut at: i64 = 0;
    limit {
        expr r = find[text +% at, s_text];
        if[r < 0] {
            return 0 -% 1;
        };
        expr p = at +% r;
        expr e = p +% m;
        if[(p == 0 || is_wordy[byte_of[text +% p -% 1]] == 0) && is_wordy[byte_of[text +% e]] == 0] {
            expr nx = byte_of[text +% e +% 1];
            if[stop == 0 || (byte_of[text +% e] == 46 && (nx == 0 || nx == 32))] {
                return e;
            };
        };
        set at = p +% 1;
    };
    return 0 -% 1;
}

/*
 * the cause why with what the because row says worked in:
 *
 *   ... its first value is a signed 64-bit integer, the type 'buf' got at line 8.
 *   ... 'x' got its type at line 8.     the type is named, but not last
 *   ... 'x' is str because of line 8.   the type is not named
 *
 * A cause that already gives the name, the type and the line stays as it is.
 */
func with_because[why: i64, because: i64] return[i64] {
    if[zork_prose_takes[because] == 0] {
        return why;
    };
    expr isat = find[because, " is "];
    expr bat  = find[because, " because of line "];
    expr name = buf_new[32];
    buf_byte[name, 39];
    buf_mem[name, because, isat];
    buf_byte[name, 39];
    buf_byte[name, 0];
    expr x = cstr_at[buf_data[name]];
    // "line N"
    expr where = buf_new[24];
    mut p: i64 = because +% bat +% 12;
    limit[byte_of[p] != 0 && byte_of[p] != 58][p +%= 1] {
        buf_byte[where, byte_of[p]];
    };
    buf_byte[where, 0];
    expr line     = cstr_at[buf_data[where]];
    expr ty       = cstr_at[fe_cstr_of[because +% isat +% 4, bat -% isat -% 4]];
    expr noun     = zork_noun_find[cstr_addr[ty]];
    mut said: i64 = 0 -% 1; // where the type ends in why
    mut last: i64 = 0 -% 1; // the same, at the end of a sentence
    if[why != 0] {
        set said = find_phrase[why, ty, 0];
        set last = find_phrase[why, ty, 1];
        if[said < 0 && noun >= 0] {
            set said = find_phrase[why, zork_noun_text[noun], 0];
            set last = find_phrase[why, zork_noun_text[noun], 1];
        };
        if[said >= 0 && find[why, x] >= 0 && find_phrase[why, line, 0] >= 0] {
            return why;
        };
    };
    expr b = buf_new[160];
    if[last >= 0] {
        buf_mem[b, why, last];
        buf_cstr[b, ", the type "];
        buf_cstr[b, x];
        buf_cstr[b, " got at "];
        buf_cstr[b, line];
        buf_cstr[b, cstr_at[why +% last]];
    } else {
        if[why != 0 && cstr_len[cstr_at[why]] > 0] {
            buf_cstr[b, cstr_at[why]];
            buf_cstr[b, " "];
        };
        buf_cstr[b, x];
        if[said >= 0] {
            buf_cstr[b, " got its type at "];
        } else {
            buf_cstr[b, " is "];
            buf_cstr[b, ty];
            buf_cstr[b, " because of "];
        };
        buf_cstr[b, line];
        buf_cstr[b, "."];
    };
    buf_byte[b, 0];
    return buf_data[b];
}

/*
 * the paragraph of a report, as a C string, or 0 when there is nothing to
 * say. Each argument is a C string of finished sentences, or 0; where names
 * the construct the report is in ("the function 'main'") and gets a sentence
 * of its own unless the cause already says it. because is the row's text,
 * worked into the cause when zork_prose_takes it.
 */
export func zork_prose_text[where: i64, why: i64, because: i64, fix: i64, see: i64] return[i64] {
    expr para = zp_rel[R_PARA];
    if[where != 0 && cstr_len[cstr_at[where]] > 0 && (why == 0 || find[why, cstr_at[where]] < 0)] {
        expr w = buf_new[96];
        put_where[w, where];
        buf_cstr[w, "."];
        buf_byte[w, 0];
        add[para, buf_data[w], "context"];
    };
    add[para, with_because[why, because], "cause"];
    add[para, fix, "fix"];
    add[para, see, "related"];
    mut plan: i64 = para;
    expr r        = zp_schema_find[cstr_addr["diag"], 4];
    if[r != 0] {
        set plan = zp_schema_apply[r, para];
    };
    expr t = buf_new[256];
    zp_realise[t, plan];
    if[buf_len[t] == 0] {
        return 0;
    };
    expr said = zg_refer[t, 1];
    expr out  = buf_new[buf_len[said] +% 1];
    buf_mem[out, buf_data[said], buf_len[said]];
    buf_byte[out, 0];
    return buf_data[out];
}
