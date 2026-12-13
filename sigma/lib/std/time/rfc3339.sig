/*
 * std/time/rfc3339 — RFC 3339 timestamps (the internet profile of ISO 8601).
 *
 *   expr dt = rfc3339::parse["2026-11-26T09:30:00.25+01:00"]?;
 *   expr t  = civil::to_unix[dt];
 *   mut buf: array[u8, 40];
 *   expr n  = rfc3339::format[civil::from_unix[t, 0], buf[..], rfc3339::FRAC_AUTO];
 *   expr s  = rfc3339::format_owned[dt, 3]?;  // "2026-11-26T09:30:00.250+01:00"
 *
 * Parsing accepts `T`, `t` or a space between date and time, `Z`/`z` or
 * ±HH:MM, any number of fraction digits (beyond 9 are truncated), and a
 * leap second (:60). Fields are range-checked, including the day of month.
 * Formatting writes `Z` for offset 0 and at most 35 bytes.
 */
mode[functional];

use[std::alloc::heap];
use[std::core::strings];
use[std::collections::text];
use[std::time::civil];

const FRAC_AUTO: i64 = -1; // as many digits as needed (none for whole seconds)
const MAX_LEN: i64   = 35;

store[enum] Rfc3339Error {
    Syntax,
    Range,
    OutOfMemory,
}

private func digits[s: str, at: i64, n: i64] return[i64] {
    mut v = 0;
    over[i = 0 until n] {
        expr c = s[at + i] as i64;
        if[c < 48 || c > 57] {
            return -1;
        };
        set v = v * 10 + (c - 48);
    };
    return v;
}

// a full RFC 3339 date-time
func parse[s: str] return[civil::datetime!Rfc3339Error] {
    expr n = strings::len[s];
    if[n < 20] {
        return Err[Rfc3339Error.Syntax];
    };
    if[s[4] != 45 || s[7] != 45 || s[13] != 58 || s[16] != 58] {
        return Err[Rfc3339Error.Syntax];
    };
    expr sep = s[10];
    if[sep != 84 && sep != 116 && sep != 32] {
        return Err[Rfc3339Error.Syntax];
    };
    expr y  = digits[s, 0, 4];
    expr mo = digits[s, 5, 2];
    expr d  = digits[s, 8, 2];
    expr h  = digits[s, 11, 2];
    expr mi = digits[s, 14, 2];
    expr se = digits[s, 17, 2];
    if[y < 0 || mo < 0 || d < 0 || h < 0 || mi < 0 || se < 0] {
        return Err[Rfc3339Error.Syntax];
    };
    mut at    = 19;
    mut nanos = 0;
    if[s[at] == 46] {
        set at += 1;
        expr start = at;
        mut scale  = 100000000;
        limit[at < n && s[at] >= 48 && s[at] <= 57] {
            set nanos += ((s[at] as i64) - 48) * scale;
            set scale = scale / 10;
            set at += 1;
        };
        if[at == start] {
            return Err[Rfc3339Error.Syntax];
        };
    };
    if[at >= n] {
        return Err[Rfc3339Error.Syntax];
    };
    mut off = 0;
    expr z  = s[at];
    if[z == 90 || z == 122] {
        set at += 1;
    } else {
        if[(z != 43 && z != 45) || at + 6 != n || s[at + 3] != 58] {
            return Err[Rfc3339Error.Syntax];
        };
        expr oh = digits[s, at + 1, 2];
        expr om = digits[s, at + 4, 2];
        if[oh < 0 || om < 0] {
            return Err[Rfc3339Error.Syntax];
        };
        if[oh > 23 || om > 59] {
            return Err[Rfc3339Error.Range];
        };
        set off = oh * 60 + om;
        if[z == 45] {
            set off = 0 - off;
        };
        set at += 6;
    };
    if[at != n] {
        return Err[Rfc3339Error.Syntax];
    };
    expr dt = civil::datetime[
        year = y,
        month = mo,
        day = d,
        hour = h,
        minute = mi,
        second = se,
        nanos = nanos,
        offset = off,
    ];
    if[!civil::valid[dt]] {
        return Err[Rfc3339Error.Range];
    };
    return Ok[dt];
}

// Unix nanoseconds of a timestamp
func parse_unix_nanos[s: str] return[i64!Rfc3339Error] {
    expr dt = parse[s]?;
    return Ok[civil::to_unix_nanos[dt]];
}

private func put[buf: mut slice[u8], at: i64, v: i64, n: i64] {
    mut x = v;
    mut i = n - 1;
    limit[i >= 0] {
        set buf[at + i] = (48 + x % 10) as u8;
        set x           = x / 10;
        set i -= 1;
    };
}

// dt into buf (at least MAX_LEN bytes); frac is the fraction digits, 0..9,
// or FRAC_AUTO. Returns the length, or -1 when buf is short or the year is
// outside 0..9999
func format[dt: civil::datetime, buf: mut slice[u8], frac: i64] return[i64] {
    if[(buf.len as i64) < MAX_LEN || dt.year < 0 || dt.year > 9999] {
        return -1;
    };
    put[buf, 0, dt.year, 4];
    set buf[4] = 45;
    put[buf, 5, dt.month, 2];
    set buf[7] = 45;
    put[buf, 8, dt.day, 2];
    set buf[10] = 84;
    put[buf, 11, dt.hour, 2];
    set buf[13] = 58;
    put[buf, 14, dt.minute, 2];
    set buf[16] = 58;
    put[buf, 17, dt.second, 2];
    mut at = 19;
    mut nd = frac;
    if[nd < 0] {
        set nd = 9;
        mut v  = dt.nanos;
        if[v == 0] {
            set nd = 0;
        };
        limit[nd > 0 && v % 10 == 0] {
            set v = v / 10;
            set nd -= 1;
        };
    };
    if[nd > 9] {
        set nd = 9;
    };
    if[nd > 0] {
        set buf[at] = 46;
        mut v       = dt.nanos;
        over[k = nd until 9] {
            set v = v / 10;
        };
        put[buf, at + 1, v, nd];
        set at += nd + 1;
    };
    if[dt.offset == 0] {
        set buf[at] = 90;
        return at + 1;
    };
    mut o       = dt.offset;
    set buf[at] = 43;
    if[o < 0] {
        set buf[at] = 45;
        set o       = 0 - o;
    };
    put[buf, at + 1, o / 60, 2];
    set buf[at + 3] = 58;
    put[buf, at + 4, o % 60, 2];
    return at + 6;
}

// format into a fresh heap string
func format_owned[dt: civil::datetime, frac: i64] return[own str!Rfc3339Error] {
    mut buf: array[u8, 40];
    expr n = format[dt, buf[..], frac];
    if[n < 0] {
        return Err[Rfc3339Error.Range];
    };
    mut b = text::builder_new[heap::default_allocator[]];
    match b.append[buf[0 until n] as str] {
        Ok[_] => {},
        Err[e] => {
            b.release[];
            return Err[Rfc3339Error.OutOfMemory];
        },
    };
    expr out = b.to_owned[];
    b.release[];
    match out {
        Ok[s] => { return Ok[s]; },
        Err[e] => { return Err[Rfc3339Error.OutOfMemory]; },
    };
}
