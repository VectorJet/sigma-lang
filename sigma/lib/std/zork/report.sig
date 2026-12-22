/*
 * std/zork/report — Zork reports from a running program (book 23.21).
 *
 * Tools written in Sigma (a build script, a linker, a game's asset checker)
 * report problems the way the compiler does:
 *
 *   mut r = zork::error["GFX001", "Sprite is 80 pixels wide"];
 *   r.at["assets/hero.png", 1, 1];
 *   r.why["A sprite is at most 64 by 64 pixels."];
 *   r.fix["Split the sprite into tiles."];
 *   r.book["4.2"];
 *   zork::report[r];
 *   ...
 *   return zork::finish[];      // 1 when any error was reported
 *
 * prints, to stderr,
 *
 *   [Zork][Runtime] error[GFX001]: Sprite is 80 pixels wide
 *    --> assets/hero.png:1:1
 *      = why:  A sprite is at most 64 by 64 pixels.
 *      = fix:  Split the sprite into tiles.
 *      = book: 4.2
 *
 * The rows are the compiler's (note, why, fix, try, book), in its order. A
 * report's banner is "Runtime" unless op banner[...] names a domain, as a
 * library's `@zork domain[...]` does at compile time.
 */

mode[functional];

use[std::platform::syscall::calls];

const SEV_ERROR: i64   = 0;
const SEV_WARNING: i64 = 1;

store Report {
    mut severity:     i64;
    mut banner_text:  str;
    mut code_text:    str;
    mut code_no:      i64;
    mut message_text: str;
    mut type_text:    str;
    mut path_text:    str;
    mut line_no:      i64;
    mut col_no:       i64;
    mut note_text:    str;
    mut why_text:     str;
    mut fix_text:     str;
    mut try_text:     str;
    mut book_text:    str;
    mut show_trace:   bool;

    // where it happened: a path, and its line and column (0 when unknown)
    op at[self: Report, path: str, line: i64, col: i64] {
        set self.path_text = path;
        set self.line_no   = line;
        set self.col_no    = col;
    }
    op banner[self: Report, name: str] { set self.banner_text = name; }
    op note[self: Report, text: str] { set self.note_text = text; }
    op why[self: Report, text: str] { set self.why_text = text; }
    op fix[self: Report, text: str] { set self.fix_text = text; }
    op try_code[self: Report, text: str] { set self.try_text = text; }
    op book[self: Report, section: str] { set self.book_text = section; }
    op is_error[self: Report] return[bool] { return self.severity == SEV_ERROR; }
    op code[self: Report] return[str] { return self.code_text; }
    op message[self: Report] return[str] { return self.message_text; }
}

mut G_errors: i64   = 0;
mut G_warnings: i64 = 0;

isolated func make[sev: i64, code: str, message: str] return[Report from code, message] {
    return Report[
        severity = sev,
        banner_text = "Runtime",
        code_text = code,
        code_no = -1,
        message_text = message,
        type_text = "",
        path_text = "",
        line_no = 0,
        col_no = 0,
        note_text = "",
        why_text = "",
        fix_text = "",
        try_text = "",
        book_text = "",
        show_trace = false,
    ];
}

// a new error report
func error[code: str, message: str] return[Report from code, message] {
    return make[SEV_ERROR, code, message];
}

// an error type's name is printed before a bare variant (ProcError.Failed)
// when it is a plain name; an inferred or composed set's is not
isolated func plain_type_name[t: str] return[str] {
    if[t.len == 0 || !((t[0] >= 65 && t[0] <= 90) || (t[0] >= 97 && t[0] <= 122))] {
        return "";
    };
    mut i: i64 = 0;
    limit[i < t.len as i64][i += 1] {
        expr c = t[i];
        if[!((c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c == 58)] {
            return "";
        };
    };
    return t;
}

// a report from an error value (book 23.8). The message is e.message[]
// when E has that op, else the variant name (@tagName) of an errset or
// enum. Ops E may also have: code (i64), why, fix, note, book (str).
func from_error[E][e: E] return[Report] {
    mut r = make[SEV_ERROR, "", ""];
    if[@hasOp[E, "message"]] {
        set r.message_text = e.message[];
    } else {
        set r.message_text = @tagName[e];
        set r.type_text    = plain_type_name[@typeName[e]];
    };
    if[@hasOp[E, "code"]] {
        set r.code_no = e.code[];
    };
    if[@hasOp[E, "why"]] {
        set r.why_text = e.why[];
    };
    if[@hasOp[E, "fix"]] {
        set r.fix_text = e.fix[];
    };
    if[@hasOp[E, "note"]] {
        set r.note_text = e.note[];
    };
    if[@hasOp[E, "book"]] {
        set r.book_text = e.book[];
    };
    return r;
}

// from_error for isolated code (a thread's entry): E's ops must be
// isolated or pure, as everything a thread calls is (book 5.13)
isolated func from_error_isolated[E][e: E] return[Report] {
    mut r = make[SEV_ERROR, "", ""];
    if[@hasOp[E, "message"]] {
        set r.message_text = e.message[];
    } else {
        set r.message_text = @tagName[e];
        set r.type_text    = plain_type_name[@typeName[e]];
    };
    if[@hasOp[E, "code"]] {
        set r.code_no = e.code[];
    };
    if[@hasOp[E, "why"]] {
        set r.why_text = e.why[];
    };
    if[@hasOp[E, "fix"]] {
        set r.fix_text = e.fix[];
    };
    if[@hasOp[E, "note"]] {
        set r.note_text = e.note[];
    };
    if[@hasOp[E, "book"]] {
        set r.book_text = e.book[];
    };
    return r;
}

// is there a zork handler (book 23.9)? It receives boundary errors too
isolated effect[none] func has_handler[] return[bool] = @sigil {
    %h = call i64 @__sigma_zork_has_handler()
    %b = cne i64 %h, 0
    ret bool %b
};

isolated effect[io] func dispatch_raw[p: i64, n: i64] = @sigil {
    %p = arg p
    %n = arg n
    %d = bitcast i64 %p to ptr(u8)
    call void @__sigma_zork_dispatch(ptr(u8) %d, i64 %n)
    halt
};

// hand the message to the zork handler; never returns
isolated func dispatch[msg: str] {
    @unsafe {
        dispatch_raw[bitcast[msg.data, i64], msg.len as i64];
    };
}

// the return trace (book 23.5.1): the runtime's frames, origin first
isolated effect[none] func trace_count[] return[i64] = @sigil {
    %n = call i64 @__sigma_trace_count()
    ret i64 %n
};

isolated effect[none] func trace_path[i: i64] return[i64] = @sigil {
    %i = arg i
    %p = call i64 @__sigma_trace_path(i64 %i)
    ret i64 %p
};

isolated effect[none] func trace_pos[i: i64] return[i64] = @sigil {
    %i = arg i
    %p = call i64 @__sigma_trace_pos(i64 %i)
    ret i64 %p
};

// rows an onerror body adds to the error leaving it (book 23.7.3); the
// boundary report prints them. The text is copied (152 bytes at most).
isolated effect[none] func ctx_add_raw[kind: i64, p: i64, n: i64] = @sigil {
    %k = arg kind
    %p = arg p
    %n = arg n
    %t = bitcast i64 %p to ptr(u8)
    call void @__sigma_ctx_add(i64 %k, ptr(u8) %t, i64 %n)
    ret void
};

isolated func ctx_add[kind: i64, text: str] {
    @unsafe {
        ctx_add_raw[kind, bitcast[text.data, i64], text.len as i64];
    };
}

// in an onerror body: a `= note:` row for the error on its way out
isolated func note[text: str] { ctx_add[0, text]; }
// ... a `= why:` row
isolated func why[text: str] { ctx_add[1, text]; }
// ... a `= fix:` row
isolated func fix[text: str] { ctx_add[2, text]; }

// rows for the error a library is about to return (book 23.7.3): call them
// right before `return Err[...]`, so a boundary report says what failed,
// not only which variant (std::process: the command and its exit code)
isolated effect[none] func attach_raw[kind: i64, p: i64, n: i64] = @sigil {
    %k = arg kind
    %p = arg p
    %n = arg n
    %t = bitcast i64 %p to ptr(u8)
    call void @__sigma_ctx_attach(i64 %k, ptr(u8) %t, i64 %n)
    ret void
};

isolated func attach[kind: i64, text: str] {
    @unsafe {
        attach_raw[kind, bitcast[text.data, i64], text.len as i64];
    };
}

// a `= note:` row on the error about to be returned
isolated func attach_note[text: str] { attach[0, text]; }
// attach_note[label + text], joined here (a row holds 152 bytes at most)
isolated func attach_note_with[label: str, text: str] {
    mut b: array[u8, 152];
    mut n: i64 = 0;
    over[i = 0 until label.len] {
        if[n < 152] { set b[n] = label[i]; set n += 1; };
    };
    over[i = 0 until text.len] {
        if[n < 152] { set b[n] = text[i]; set n += 1; };
    };
    attach[0, b[0 until (n as u64)] as str];
}

// ... a `= why:` row
isolated func attach_why[text: str] { attach[1, text]; }
// ... a `= fix:` row
isolated func attach_fix[text: str] { attach[2, text]; }

isolated effect[none] func ctx_count[] return[i64] = @sigil {
    %n = call i64 @__sigma_ctx_count()
    ret i64 %n
};

isolated effect[none] func ctx_field[i: i64, f: i64] return[i64] = @sigil {
    %i = arg i
    %f = arg f
    %v = call i64 @__sigma_ctx_field(i64 %i, i64 %f)
    ret i64 %v
};

// an Err that left main (book 23.8): report it, return the exit status.
// The compiler's main glue calls this when main returns T!E. A program
// with a zork handler gets the error there instead (book 23.9).
func boundary[E][e: E] return[i64] {
    mut r            = from_error[e];
    set r.show_trace = true;
    if[has_handler[]] {
        dispatch[r.message_text];
    };
    report[r];
    return 1;
}

// an Err that left a thread entry (book 23.8): render it, then end the
// whole program with exit status 1. Never returns.
isolated func fail[E][e: E] {
    mut r            = from_error_isolated[e];
    set r.show_trace = true;
    if[has_handler[]] {
        dispatch[r.message_text];
    };
    render[r];
    @unsafe {
        calls::sys_exit_group[1];
    };
}

// a new warning report
func warning[code: str, message: str] return[Report from code, message] {
    return make[SEV_WARNING, code, message];
}

// render r to stderr and count it
func report[r: Report] {
    if[r.severity == SEV_ERROR] {
        set G_errors += 1;
    } else {
        set G_warnings += 1;
    };
    render[r];
}

// render r to stderr, the compiler's layout. It counts nothing, allocates
// nothing (one stack buffer, one write) and calls only isolated code, so a
// thread's entry, a panic path or an out-of-memory report can use it.
const OUT_CAP: i64 = 2048;

store Out {
    mut data: array[u8, 2048];
    mut n:    i64;
}

isolated func out_str[o: inout ptr[Out], s: str] {
    over[i = 0 until s.len] {
        if[o.n < OUT_CAP] {
            set o.data[o.n] = s[i];
            set o.n += 1;
        };
    };
}

isolated func out_int[o: inout ptr[Out], v: i64] {
    if[v < 0] {
        out_str[o, "-"];
        out_int[o, 0 - v];
        return;
    };
    if[v >= 10] {
        out_int[o, v / 10];
    };
    if[o.n < OUT_CAP] {
        set o.data[o.n] = (48 + v % 10) as u8;
        set o.n += 1;
    };
}

// a NUL-terminated path at address p
isolated func out_cpath[o: inout ptr[Out], p: i64] {
    @unsafe {
        mut k: i64 = 0;
        limit[(deref[bitcast[p + k, rawptr], u8] as i64) != 0 && o.n < OUT_CAP][k += 1] {
            set o.data[o.n] = deref[bitcast[p + k, rawptr], u8];
            set o.n += 1;
        };
    };
}

// one trace frame: path:line:col, and "  (xN)" when it repeats N times
isolated func out_frame[o: inout ptr[Out], first: bool, p: i64, pos: i64, times: i64] {
    if[first] {
        out_str[o, "   = trace: "];
    } else {
        out_str[o, "            "];
    };
    out_cpath[o, p];
    out_str[o, ":"];
    out_int[o, pos >> 24];
    out_str[o, ":"];
    out_int[o, pos & 16777215];
    if[times > 1] {
        out_str[o, "  (x"];
        out_int[o, times];
        out_str[o, ")"];
    };
    out_str[o, "\n"];
}

// the rows onerror bodies added, innermost first
isolated func out_ctx[o: inout ptr[Out]] {
    expr n     = ctx_count[];
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr k = ctx_field[i, 0];
        if[k == 1] {
            out_str[o, "   = why:  "];
        } elif[k == 2] {
            out_str[o, "   = fix:  "];
        } else {
            out_str[o, "   = note: "];
        };
        expr len = ctx_field[i, 1];
        expr p   = ctx_field[i, 2];
        @unsafe {
            mut j: i64 = 0;
            limit[j < len && o.n < OUT_CAP][j += 1] {
                set o.data[o.n] = deref[bitcast[p + j, rawptr], u8];
                set o.n += 1;
            };
        };
        out_str[o, "\n"];
    };
}

// `= trace:` rows: where the error started, then each `?` that passed it
// on; a frame repeated in a row (recursion) is one row with its count
isolated func out_trace[o: inout ptr[Out]] {
    expr n         = trace_count[];
    mut shown: i64 = n;
    if[shown > 32] {
        set shown = 32;
    };
    mut first: bool = true;
    mut i: i64      = 0;
    limit[i < shown] {
        expr p     = trace_path[i];
        expr pos   = trace_pos[i];
        mut j: i64 = i + 1;
        limit[j < shown && trace_path[j] == p && trace_pos[j] == pos][j += 1] {};
        if[p != 0] {
            out_frame[o, first, p, pos, j - i];
            set first = false;
        };
        set i = j;
    };
    if[n > shown] {
        out_str[o, "            ... and "];
        out_int[o, n - shown];
        out_str[o, " more\n"];
    };
}

isolated func out_row[o: inout ptr[Out], label: str, text: str] {
    if[text.len > 0] {
        out_str[o, "   = "];
        out_str[o, label];
        out_str[o, text];
        out_str[o, "\n"];
    };
}

isolated func render[r: Report] {
    mut out = Out[n = 0];
    out_str[addr[out], "[Zork]["];
    out_str[addr[out], r.banner_text];
    if[r.severity == SEV_ERROR] {
        out_str[addr[out], "] error"];
    } else {
        out_str[addr[out], "] warning"];
    };
    if[r.code_text.len > 0] {
        out_str[addr[out], "["];
        out_str[addr[out], r.code_text];
        out_str[addr[out], "]"];
    } elif[r.code_no >= 0] {
        out_str[addr[out], "(code "];
        out_int[addr[out], r.code_no];
        out_str[addr[out], ")"];
    };
    out_str[addr[out], ": "];
    if[r.type_text.len > 0] {
        out_str[addr[out], r.type_text];
        out_str[addr[out], "."];
    };
    out_str[addr[out], r.message_text];
    out_str[addr[out], "\n"];
    if[r.path_text.len > 0] {
        out_str[addr[out], " --> "];
        out_str[addr[out], r.path_text];
        if[r.line_no > 0] {
            out_str[addr[out], ":"];
            out_int[addr[out], r.line_no];
            out_str[addr[out], ":"];
            out_int[addr[out], r.col_no];
        };
        out_str[addr[out], "\n"];
    };
    out_row[addr[out], "note: ", r.note_text];
    out_row[addr[out], "why:  ", r.why_text];
    out_row[addr[out], "fix:  ", r.fix_text];
    out_row[addr[out], "try:  ", r.try_text];
    out_row[addr[out], "book: ", r.book_text];
    if[r.show_trace] {
        out_ctx[addr[out]];
        out_trace[addr[out]];
    };
    out_str[addr[out], "\n"];
    @unsafe {
        calls::sys_write[2, bitcast[addr[out.data], i64], out.n];
    };
}

// the reports so far
func errors[] return[i64] { return G_errors; }
func warnings[] return[i64] { return G_warnings; }

// the exit status a tool should return: 1 when any error was reported
func finish[] return[i64] {
    if[G_errors > 0] {
        return 1;
    };
    return 0;
}
