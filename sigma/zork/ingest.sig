/*
 * zork/ingest — reports from the toolchain's C programs (sigil, sigcc).
 *
 * sigc names a report file in SIGMA_ZORK_REPORTS when it runs one of them;
 * the tool's zork.c (sigma/zork/c) writes each report there as one line, and
 * zork_ingest replays the lines through zork_report, so a backend or C error
 * is printed, grouped, counted and summarized like any other:
 *
 *   Z2 phase code path line col msg where expected actual why fix note insert remove symbol
 *
 * Fields are tab-separated; \t \n and \\ inside one are escapes. A Z1 line
 * (one field shorter, without the symbol) is still read.
 */

use[
    buf_byte,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    read_file,
    from rt
];
use[zork_add_source from sigma::zork::sources];
use[
    zork_actual,
    zork_expected,
    zork_fix,
    zork_insert,
    zork_note,
    zork_origin,
    zork_remove,
    zork_symbol,
    zork_where,
    zork_why,
    from sigma::zork::context
];
use[zork_report from sigma::zork::zork];

const ZI_NFIELDS: i64 = 16;

// the field [p, e) unescaped, as a fresh C string
func zi_text[p: i64, e: i64] return[i64] {
    @unsafe {
        expr b     = buf_new[e -% p +% 1];
        mut i: i64 = p;
        limit[i < e][i +%= 1] {
            mut c: i64 = deref[bitcast[i, rawptr], u8] as i64;
            if[c == 92 && i +% 1 < e] {
                set i +%= 1;
                expr d = deref[bitcast[i, rawptr], u8] as i64;
                if[d == 116] {
                    set c = 9;
                } elif[d == 110] {
                    set c = 10;
                } else {
                    set c = d;
                };
            };
            buf_byte[b, c];
        };
        return buf_cstr_copy[b];
    };
}

func zi_int[s: i64] return[i64] {
    @unsafe {
        mut v: i64 = 0;
        mut i: i64 = 0;
        limit[(deref[
            bitcast[s +% i, rawptr],
            u8,
        ] as i64) >= 48 && (deref[bitcast[s +% i, rawptr], u8] as i64) <= 57][i +%= 1] {
            set v = v *% 10 +% ((deref[bitcast[s +% i, rawptr], u8] as i64) -% 48);
        };
        return v;
    };
}

// a non-empty field, or 0
func zi_opt[s: i64] return[i64] {
    @unsafe {
        if[(deref[bitcast[s, rawptr], u8] as i64) == 0] {
            return 0;
        };
        return s;
    };
}

// one report line [p, e)
func zi_line[p: i64, e: i64] {
    @unsafe {
        expr f     = fe_alloc[ZI_NFIELDS *% 8];
        mut n: i64 = 0;
        mut s: i64 = p;
        mut i: i64 = p;
        limit[i <= e && n < ZI_NFIELDS][i +%= 1] {
            if[i == e || (deref[bitcast[i, rawptr], u8] as i64) == 9] {
                set deref[bitcast[f +% n *% 8, rawptr], i64] = zi_text[s, i];
                set n +%= 1;
                set s = i +% 1;
            };
        };
        mut v1: i64 = 0;
        if[n >= 7] {
            expr tag = deref[bitcast[f, rawptr], i64];
            if[cstr_eq[tag, "Z1"] == 1 || cstr_eq[tag, "Z2"] == 1] {
                set v1 = 1;
            };
        };
        if[v1 == 0] {
            return;
        };
        expr phase      = zi_int[deref[bitcast[f +% 8, rawptr], i64]];
        expr code: cstr = cstr_at[deref[bitcast[f +% 16, rawptr], i64]];
        expr path: cstr = cstr_at[zi_opt[deref[bitcast[f +% 24, rawptr], i64]]];
        expr line       = zi_int[deref[bitcast[f +% 32, rawptr], i64]];
        mut col: i64    = zi_int[deref[bitcast[f +% 40, rawptr], i64]];
        expr msg: cstr  = cstr_at[deref[bitcast[f +% 48, rawptr], i64]];
        if[n >= 14] {
            expr where = zi_opt[deref[bitcast[f +% 56, rawptr], i64]];
            if[where != 0] { zork_where[where]; };
            expr ex: cstr = cstr_at[zi_opt[deref[bitcast[f +% 64, rawptr], i64]]];
            if[ex != null] { zork_expected[ex]; };
            expr ac: cstr = cstr_at[zi_opt[deref[bitcast[f +% 72, rawptr], i64]]];
            if[ac != null] { zork_actual[ac]; };
            expr why: cstr = cstr_at[zi_opt[deref[bitcast[f +% 80, rawptr], i64]]];
            if[why != null] { zork_why[why]; };
            expr fix: cstr = cstr_at[zi_opt[deref[bitcast[f +% 88, rawptr], i64]]];
            if[fix != null] { zork_fix[fix]; };
            expr note: cstr = cstr_at[zi_opt[deref[bitcast[f +% 96, rawptr], i64]]];
            if[note != null] { zork_note[note]; };
            expr ins: cstr = cstr_at[zi_opt[deref[bitcast[f +% 104, rawptr], i64]]];
            if[ins != null] { zork_insert[ins]; };
            expr rem = zi_opt[deref[bitcast[f +% 112, rawptr], i64]];
            if[rem != 0] { zork_remove[rem]; };
        };
        if[n >= 16] {
            expr sym_text: cstr = cstr_at[zi_opt[deref[bitcast[f +% 120, rawptr], i64]]];
            if[sym_text != null] { zork_symbol[sym_text, cstr_len[sym_text]]; };
        };
        mut src: i64 = 0 -% 1;
        mut pos: i64 = 0;
        if[path != null] {
            expr data = read_file[cstr_addr[path]];
            if[data != 0] {
                set src = zork_add_source[path, buf_data[data], buf_len[data]];
                if[line > 0] {
                    if[col < 1] {
                        set col = 1;
                    };
                    set pos = (line << 24) | col;
                };
            } else {
                zork_note[path];
            };
        };
        zork_origin[phase];
        zork_report[phase, code, msg, src, pos];
    };
}

// replay the report file at path; returns how many reports it held
export func zork_ingest[path: i64] return[i64] {
    @unsafe {
        expr b = read_file[path];
        if[b == 0] {
            return 0;
        };
        expr p         = buf_data[b];
        expr n         = buf_len[b];
        mut count: i64 = 0;
        mut i: i64     = 0;
        limit[i < n] {
            mut j: i64 = i;
            limit[j < n && (deref[bitcast[p +% j, rawptr], u8] as i64) != 10][j +%= 1] {};
            if[j > i] {
                zi_line[p +% i, p +% j];
                set count +%= 1;
            };
            set i = j +% 1;
        };
        return count;
    };
}
