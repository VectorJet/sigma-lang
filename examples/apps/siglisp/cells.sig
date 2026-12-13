/*
 * examples/apps/siglisp/cells.sig — the object arena of Σ-Lisp: interned text,
 * the cell heap, the constructors and accessors every other module builds
 * on, and the error set. A cell is four words {tag, a, b, c}; a value is a
 * cell index, so values are plain i64s and the heap never moves.
 *
 * The cell heap is a fixed arena (book 5.1: variable storage is
 * pre-allocated, there is no collector); running out of cells is a
 * LispError like any other.
 */

use[std::collections::stringmap];

/*
 * ── interned text ───────────────────────────────────────────────────────
 * Symbols, strings and error messages live in one byte arena; a text
 * value is a (offset, length) pair into it, so nothing points at a
 * stack frame and no caller has to own a buffer.
 */

const STR_CAP: i64 = 16384;

mut sbuf: array[u8, STR_CAP];
mut stop: i64 = 0;

// the intern cache (std/collections/stringmap): text already in the arena is never copied
mut names               = stringmap::stringmap[slots = 0, cap = 0, len = 0];
mut names_interned: i64 = 0;

func sview[at: i64, n: i64] return[str] {
    @unsafe {
        return view[addr[sbuf[at]], n] as str;
    };
}

// copy s into the arena and return its offset; interned text is shared
func intern[s: str] return[i64] {
    expr hit = names.get_or[s, 0 - 1];
    if[hit >= 0] {
        return hit;
    };
    expr at    = stop;
    mut i: i64 = 0;
    limit[i < s.len as i64 && stop < STR_CAP][i += 1] {
        set sbuf[stop] = s[i];
        set stop += 1;
    };
    if[names.put[s, at]] {
        set names_interned += 1;
    };
    return at;
}

// ── the cell heap ───────────────────────────────────────────────────────

const MAX_CELLS: i64 = 600000;

store cell {
    mut tag: i64;
    mut a:   i64;
    mut b:   i64;
    mut c:   i64;
}

mut heap: array[cell, MAX_CELLS];
mut hp: i64         = 1; // cell 0 is the empty list
mut high_water: i64 = 1;

// ── tags ────────────────────────────────────────────────────────────────

const T_NIL: i64   = 0;
const T_INT: i64   = 1;
const T_FLT: i64   = 2;
const T_STR: i64   = 3;
const T_SYM: i64   = 4;
const T_CONS: i64  = 5;
const T_BOOL: i64  = 6;
const T_PRIM: i64  = 7;
const T_CLOS: i64  = 8;
const T_FRAME: i64 = 9;
const T_BIND: i64  = 10;
const T_UNIT: i64  = 11;

// ── errors ──────────────────────────────────────────────────────────────

errset LispError {
    HeapFull;
    Unbalanced;
    Unbound;
    NotAFunction;
    Arity;
    DivByZero;
    BadForm;
    BadNumber;
    BadChar;
    Type;
    OutOfFuel;
}

mut err_at: i64           = 0;
mut err_len: i64          = 0;
mut last_error: LispError = LispError.HeapFull;

// record a message and hand back the error for the caller to return
func raise[t: LispError, msg: str] return[i64!LispError] {
    set err_at     = intern[msg];
    set err_len    = msg.len as i64;
    set last_error = t;
    return Err[t];
}

// the verdict of the most recent failure, for callers that caught with
// `catch` and no longer hold the error value
func last_verdict[] return[str] {
    return verdict[last_error];
}

func why[] return[str] {
    return sview[err_at, err_len];
}

func verdict[e: LispError] return[str] {
    return match e {
        HeapFull => "heap full",
        Unbalanced => "unbalanced parens",
        Unbound => "unbound symbol",
        NotAFunction => "not a function",
        Arity => "wrong number of arguments",
        DivByZero => "division by zero",
        BadForm => "malformed special form",
        BadNumber => "bad number",
        BadChar => "bad escape",
        Type => "type error",
        OutOfFuel => "out of evaluation fuel",
    };
}

// ── allocation and constructors ─────────────────────────────────────────

func alloc[tag: i64, a: i64, b: i64, c: i64] return[i64!LispError] {
    if[hp >= MAX_CELLS] {
        return raise[LispError.HeapFull, "the cell arena is full"];
    };
    expr at          = hp;
    set heap[at].tag = tag;
    set heap[at].a   = a;
    set heap[at].b   = b;
    set heap[at].c   = c;
    set hp += 1;
    if[hp > high_water] {
        set high_water = hp;
    };
    return Ok[at];
}

func nil[] return[i64] {
    return 0;
}

func mk_int[v: i64] return[i64!LispError] {
    return alloc[T_INT, v, 0, 0];
}

func flt_bits[x: f64] return[i64] {
    @unsafe {
        return bitcast[x, i64];
    };
}

func bits_flt[b: i64] return[f64] {
    @unsafe {
        return bitcast[b, f64];
    };
}

func mk_flt[x: f64] return[i64!LispError] {
    return alloc[T_FLT, flt_bits[x], 0, 0];
}

func mk_bool[b: bool] return[i64!LispError] {
    mut n: i64 = 0;
    if[b] {
        set n = 1;
    };
    return alloc[T_BOOL, n, 0, 0];
}

func mk_str[s: str] return[i64!LispError] {
    return alloc[T_STR, intern[s], s.len as i64, 0];
}

func mk_sym[s: str] return[i64!LispError] {
    return alloc[T_SYM, intern[s], s.len as i64, 0];
}

func cons[a: i64, b: i64] return[i64!LispError] {
    return alloc[T_CONS, a, b, 0];
}

func mk_prim[id: i64] return[i64!LispError] {
    return alloc[T_PRIM, id, 0, 0];
}

func mk_clos[params: i64, body: i64, env: i64] return[i64!LispError] {
    return alloc[T_CLOS, params, body, env];
}

func mk_frame[parent: i64] return[i64!LispError] {
    return alloc[T_FRAME, 0, parent, 0];
}

func mk_bind[name: i64, value: i64, nxt: i64] return[i64!LispError] {
    return alloc[T_BIND, name, value, nxt];
}

func mk_unit[] return[i64!LispError] {
    return alloc[T_UNIT, 0, 0, 0];
}

// ── accessors ───────────────────────────────────────────────────────────

func kind[i: i64] return[i64] {
    return heap[i].tag;
}

func int_of[i: i64] return[i64] {
    return heap[i].a;
}

func flt_of[i: i64] return[f64] {
    return bits_flt[heap[i].a];
}

func bool_of[i: i64] return[bool] {
    return heap[i].a == 1;
}

func head_of[i: i64] return[i64] {
    return heap[i].a;
}

func tail_of[i: i64] return[i64] {
    return heap[i].b;
}

func sym_text[i: i64] return[str] {
    return sview[heap[i].a, heap[i].b];
}

func str_text[i: i64] return[str] {
    return sview[heap[i].a, heap[i].b];
}

// the text of a string or symbol cell; empty for anything else
func text_of[i: i64] return[str] {
    if[kind[i] == T_STR || kind[i] == T_SYM] {
        return sview[heap[i].a, heap[i].b];
    };
    return "";
}

func prim_id[i: i64] return[i64] {
    return heap[i].a;
}

func params_of[i: i64] return[i64] {
    return heap[i].a;
}

func body_of[i: i64] return[i64] {
    return heap[i].b;
}

func env_of[i: i64] return[i64] {
    return heap[i].c;
}

func binds_of[i: i64] return[i64] {
    return heap[i].a;
}

func parent_of[i: i64] return[i64] {
    return heap[i].b;
}

func bind_sym[i: i64] return[i64] {
    return heap[i].a;
}

func bind_val[i: i64] return[i64] {
    return heap[i].b;
}

func bind_next[i: i64] return[i64] {
    return heap[i].c;
}

// ── lists ───────────────────────────────────────────────────────────────

func is_pair[i: i64] return[bool] {
    return i != 0 && kind[i] == T_CONS;
}

// Interning makes name equality a comparison of arena offsets and lengths
// — the same name always lands at the same offset, so no bytes are read.
func same_name[a: i64, b: i64] return[bool] {
    return heap[a].a == heap[b].a && heap[a].b == heap[b].b;
}

// the symbol i names the text s? (a length check plus the bytes — no
// hash lookup, since call forms ask this of several keywords in a row)
func sym_is[i: i64, s: str] return[bool] {
    if[kind[i] != T_SYM] {
        return false;
    };
    return sym_text[i] == s;
}

// the n-th element of a proper list, or nil when it runs out
func nth[l: i64, n: i64] return[i64] {
    mut cur    = l;
    mut k: i64 = 0;
    limit[k < n && is_pair[cur]][k += 1] {
        set cur = tail_of[cur];
    };
    if[!is_pair[cur]] {
        return 0;
    };
    return head_of[cur];
}

// the length of a binding chain (bind cells, not cons cells)
func binds_count[head: i64] return[i64] {
    mut b      = head;
    mut n: i64 = 0;
    limit[b != 0][n += 1] {
        set b = bind_next[b];
    };
    return n;
}

func list_len[l: i64] return[i64] {
    mut cur    = l;
    mut n: i64 = 0;
    limit[is_pair[cur]][n += 1] {
        set cur = tail_of[cur];
    };
    return n;
}

// ── printing ────────────────────────────────────────────────────────────

func show[i: i64, sep: str] {
    match kind[i] {
        T_NIL => io::print[sep, "()"],
        T_INT => io::print[sep, heap[i].a],
        T_FLT => io::print[sep, bits_flt[heap[i].a]],
        T_STR => { io::print[sep, "\"", str_text[i], "\""]; },
        T_SYM => io::print[sep, sym_text[i]],
        T_BOOL => { if[heap[i].a == 1] { io::print[sep, "#t"]; } else { io::print[sep, "#f"]; } },
        T_PRIM => { io::print[sep, "<builtin ", heap[i].a, ">"]; },
        T_CLOS => io::print[sep, "<lambda>"],
        T_UNIT => io::print[sep, "#<void>"],
        T_CONS => { io::print[sep, "("]; show_tail[i, ""]; io::print[")"]; },
        _ => io::print[sep, "<?>"],
    };
}

func show_tail[i: i64, sep: str] {
    show[head_of[i], sep];
    expr rest = tail_of[i];
    if[is_pair[rest]] {
        show_tail[rest, " "];
        return;
    };
    if[rest != 0] {
        show[rest, " . "];
    };
}
