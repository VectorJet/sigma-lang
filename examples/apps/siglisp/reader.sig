/*
 * examples/apps/siglisp/reader.sig — the Σ-Lisp reader: script text in, a list
 * of forms out (cells, not text). It is a recursive-descent reader over a
 * cursor into the text, which stays a parameter throughout — nothing is
 * stored into a global, so the caller keeps ownership of its buffer.
 */

use[cells];

// ── the cursor ──────────────────────────────────────────────────────────

mut pos: i64     = 0;
mut depth: i64   = 0;
mut deepest: i64 = 0;

func reset[] {
    set pos     = 0;
    set depth   = 0;
    set deepest = 0;
}

func at_end[text: str] return[bool] {
    return pos >= text.len as i64;
}

func peek[text: str] return[i64] {
    if[at_end[text]] {
        return 0 - 1;
    };
    return text[pos] as i64;
}

func is_digit[c: i64] return[bool] {
    return c >= 48 && c <= 57;
}

func is_space[c: i64] return[bool] {
    return c == 32 || c == 9 || c == 10 || c == 13;
}

// byte codes the number readers test against
const CH_PLUS: i64  = 43;
const CH_MINUS: i64 = 45;
const CH_DOT: i64   = 46;

// a delimiter ends a symbol or a number
func is_delim[c: i64] return[bool] {
    return is_space[c] || c == 40 || c == 41 || c == 59 || c == 34;
}

// ── whitespace and comments ─────────────────────────────────────────────

func skip_comment[text: str] {
    limit[!at_end[text]][pos += 1] {
        if[peek[text] == 10] {
            set pos += 1;
            break;
        };
    };
}

func skip_ws[text: str] {
    limit {
        if[at_end[text]] {
            break;
        };
        expr c = peek[text];
        if[c == 59] {
            skip_comment[text];
        } elif[is_space[c]] {
            set pos += 1;
        } else {
            break;
        };
    };
}

// ── numbers ─────────────────────────────────────────────────────────────
// an integer, or a float spelled with a fraction part; a leading sign is
// allowed. Both readers walk the token's span and fold it digit by digit.

pred nonneg[i: i64] = i >= 0;

pre[lo <= hi]
func parse_int[text: str, lo: nonneg[i64], hi: i64] return[i64] {
    mut i         = lo;
    mut sign: i64 = 1;
    if[(text[i] as i64) == CH_PLUS || (text[i] as i64) == CH_MINUS] {
        if[(text[i] as i64) == CH_MINUS] {
            set sign = 0 - 1;
        };
        set i += 1;
    };
    mut acc: i64 = 0;
    limit[i < hi && is_digit[text[i] as i64]][i += 1] {
        set acc = acc * 10 + (text[i] as i64 - 48);
    };
    return sign * acc;
}

pre[lo <= hi]
func parse_flt[text: str, lo: nonneg[i64], hi: i64] return[f64] {
    mut i         = lo;
    mut sign: f64 = 1.0;
    if[(text[i] as i64) == CH_PLUS || (text[i] as i64) == CH_MINUS] {
        if[(text[i] as i64) == CH_MINUS] {
            set sign = 0.0 - 1.0;
        };
        set i += 1;
    };
    mut whole: f64 = 0.0;
    limit[i < hi && is_digit[text[i] as i64]][i += 1] {
        set whole = whole * 10.0 + (text[i] as i64 - 48) as f64;
    };
    if[i < hi && (text[i] as i64) == CH_DOT] {
        set i += 1;
        mut scale: f64 = 0.1;
        limit[i < hi && is_digit[text[i] as i64]][i += 1] {
            set whole = whole + (text[i] as i64 - 48) as f64 * scale;
            set scale = scale * 0.1;
        };
    };
    return sign * whole;
}

func is_number_span[text: str, lo: i64, hi: i64] return[bool] {
    mut i = lo;
    if[(text[i] as i64) == CH_PLUS || (text[i] as i64) == CH_MINUS] {
        set i += 1;
    };
    if[i >= hi || !is_digit[text[i] as i64]] {
        return false;
    };
    limit[i < hi][i += 1] {
        expr c = text[i] as i64;
        if[!is_digit[c] && c != 46] {
            return false;
        };
    };
    return true;
}

func is_float_span[text: str, lo: i64, hi: i64] return[bool] {
    mut i = lo;
    limit[i < hi][i += 1] {
        if[(text[i] as i64) == CH_DOT] {
            return true;
        };
    };
    return false;
}

// ── strings, booleans, symbols ──────────────────────────────────────────

const LBR: i64      = 40;
const RBR: i64      = 41;
const HASH: i64     = 35;
const QT: i64       = 34;
const MAX_TEXT: i64 = 256;

// the escapes a string literal understands (book 4.5)
func unescape[c: i64] return[i64] {
    if[c == 110] { return 10; };
    if[c == 116] { return 9; };
    if[c == 114] { return 13; };
    if[c == 48] { return 0; };
    if[c == 92] { return 92; };
    if[c == 34] { return 34; };
    return 0 - 1;
}

// the decoded bytes collect in a frame buffer, then land in the arena
func read_string[text: str] return[i64!cells::LispError] {
    @unsafe {
        set pos += 1; // the opening quote
        mut buf: array[u8, MAX_TEXT];
        mut n: i64 = 0;
        limit {
            if[at_end[text]] {
                return cells::raise[cells::LispError.Unbalanced, "unterminated string literal"];
            };
            mut c = peek[text];
            set pos += 1;
            if[c == QT] {
                break;
            };
            if[c == 92] {
                if[at_end[text]] {
                    return cells::raise[cells::LispError.Unbalanced, "string ends in a backslash"];
                };
                expr e = unescape[peek[text]];
                if[e < 0] {
                    return cells::raise[cells::LispError.BadChar, "unknown string escape"];
                };
                set c = e;
                set pos += 1;
            };
            if[n >= MAX_TEXT] {
                return cells::raise[cells::LispError.BadForm, "string literal is too long"];
            };
            set buf[n] = c as u8;
            set n += 1;
        };
        return cells::mk_str[view[addr[buf[0]], n] as str];
    };
}

// the `#t` / `#f` literals
func read_bool[text: str] return[i64!cells::LispError] {
    set pos += 1;
    if[at_end[text]] {
        return cells::raise[cells::LispError.BadForm, "stray #"];
    };
    expr c = peek[text];
    set pos += 1;
    if[c == 116] {
        return cells::mk_bool[true];
    };
    if[c == 102] {
        return cells::mk_bool[false];
    };
    return cells::raise[cells::LispError.BadForm, "expected #t or #f"];
}

// everything up to the next delimiter: a number, or a symbol
func read_atom[text: str] return[i64!cells::LispError] {
    expr lo = pos;
    limit[!at_end[text] && !is_delim[peek[text]]][pos += 1] {
    };
    expr hi = pos;
    if[hi == lo] {
        return cells::raise[cells::LispError.BadForm, "unexpected character"];
    };
    if[is_number_span[text, lo, hi]] {
        if[is_float_span[text, lo, hi]] {
            return cells::mk_flt[parse_flt[text, lo, hi]];
        };
        return cells::mk_int[parse_int[text, lo, hi]];
    };
    if[is_digit[text[lo] as i64]] {
        return cells::raise[cells::LispError.BadNumber, "malformed number"];
    };
    // Sigma ranges are inclusive (book 2.2.4), so the span ends at hi - 1
    return cells::mk_sym[text[lo..hi - 1]];
}

func read_list[text: str] return[i64!cells::LispError] {
    mut items: i64 = 0;
    mut last: i64  = 0;
    limit {
        skip_ws[text];
        if[at_end[text]] {
            return cells::raise[cells::LispError.Unbalanced, "unclosed ("];
        };
        if[peek[text] == RBR] {
            set pos += 1;
            if[depth > 1] {
                set depth -= 1;
            };
            break;
        };
        expr item = read_form[text]?;
        expr tail = cells::cons[item, cells::nil[]]?;
        if[last == 0] {
            set items = tail;
        } else {
            set cells::heap[last].b = tail;
        };
        set last = tail;
    };
    return Ok[items];
}

// one datum, whatever it is
func read_form[text: str] return[i64!cells::LispError] {
    skip_ws[text];
    if[at_end[text]] {
        return cells::raise[cells::LispError.Unbalanced, "unexpected end of input"];
    };
    expr c = peek[text];
    if[c == LBR] {
        set pos += 1;
        set depth += 1;
        if[depth > deepest] {
            set deepest = depth;
        };
        return read_list[text];
    };
    if[c == RBR] {
        return cells::raise[cells::LispError.Unbalanced, "unexpected )"];
    };
    if[c == QT] {
        return read_string[text];
    };
    if[c == HASH] {
        return read_bool[text];
    };
    return read_atom[text];
}

// ── the entry point ─────────────────────────────────────────────────────

// every top-level form, as a list
func read_all[text: str] return[i64!cells::LispError] {
    mut forms: i64 = 0;
    mut last: i64  = 0;
    limit[!at_end[text]] {
        skip_ws[text];
        if[at_end[text]] {
            break;
        };
        expr f    = read_form[text]?;
        expr cell = cells::cons[f, cells::nil[]]?;
        if[last == 0] {
            set forms = cell;
        } else {
            set cells::heap[last].b = cell;
        };
        set last = cell;
    };
    return Ok[forms];
}
