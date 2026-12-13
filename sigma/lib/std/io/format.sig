/*
 * std/io/format — turning values into text on a writer (libsig io). Plain
 * library code over writer::writer: no compiler support, no allocation (each
 * value is formatted in a small local buffer, then written once). Every
 * function returns the number of bytes written, or a CoreError from the
 * writer. Combine with a bufw (buffered.sig) to avoid one syscall per call.
 *
 *   format::write_i64[w, -42]            -42
 *   format::write_hex[w, 255, false, 4]  00ff
 *   format::write_f64[w, 3.14159, 2]     3.14
 *   format::write_padded[w, "ab", 5, 32, false]    "   ab"
 */

mode[functional];

use[std::core::errors];
use[std::core::integers];
use[std::core::math];
use[std::io::writer];

errset FormatError {
    TooWide;
}

// ---- integers -----------------------------------------------------------------------------------

// decimal of v into the end of a 24-byte buffer; the start index
func u64_digits[buf: mut slice[u8], v: u64] return[i64] {
    mut pos: i64 = 24;
    mut x        = v;
    limit[pos > 0] {
        set pos -= 1;
        set buf[pos] = ((x % 10) as u8) + 48;
        set x        = x / 10;
        if[x == 0] {
            break;
        };
    };
    return pos;
}

func write_u64[w: writer::writer, v: u64] return[i64!errors::CoreError] {
    @unsafe {
        mut tmp: array[u8, 24];
        mut view: mut slice[u8] = tmp[..];
        expr start              = u64_digits[view, v];
        return w.write_all[bitcast[addr[tmp[start]], i64], 24 - start];
    };
}

func write_i64[w: writer::writer, v: i64] return[i64!errors::CoreError] {
    @unsafe {
        mut tmp: array[u8, 25];
        mut view: mut slice[u8] = tmp[1..];
        expr start              = u64_digits[view, integers::unsigned_abs[v]];
        mut first               = start + 1;
        if[v < 0] {
            set tmp[start] = 45;
            set first      = start;
        };
        return w.write_all[bitcast[addr[tmp[first]], i64], 25 - first];
    };
}

// hexadecimal, at least digits wide (zero padded)
func write_hex[w: writer::writer, v: u64, upper: bool, digits: i64] return[i64!errors::CoreError] {
    @unsafe {
        mut tmp: array[u8, 16];
        mut pos: i64 = 16;
        mut x        = v;
        limit[pos > 0] {
            set pos -= 1;
            expr d = (x & 15) as u8;
            mut c  = d + 48;
            if[d >= 10 && upper] {
                set c = d + 55;
            } elif[d >= 10] {
                set c = d + 87;
            };
            set tmp[pos] = c;
            set x        = x >> 4;
            if[x == 0 && 16 - pos >= digits] {
                break;
            };
        };
        return w.write_all[bitcast[addr[tmp[pos]], i64], 16 - pos];
    };
}

// ---- text ----------------------------------------------------------------------------------------

func write_str[w: writer::writer, s: str] return[i64!errors::CoreError] {
    return w.write_str[s];
}

func write_bool[w: writer::writer, b: bool] return[i64!errors::CoreError] {
    if[b] {
        return w.write_str["true"];
    };
    return w.write_str["false"];
}

// a Unicode scalar as UTF-8
func write_char[w: writer::writer, c: u32] return[i64!errors::CoreError] {
    @unsafe {
        mut tmp: array[u8, 4];
        mut n: i64 = 1;
        if[c < 128] {
            set tmp[0] = c as u8;
        } elif[c < 2048] {
            set tmp[0] = ((c >> 6) | 192) as u8;
            set tmp[1] = ((c & 63) | 128) as u8;
            set n      = 2;
        } elif[c < 65536] {
            set tmp[0] = ((c >> 12) | 224) as u8;
            set tmp[1] = (((c >> 6) & 63) | 128) as u8;
            set tmp[2] = ((c & 63) | 128) as u8;
            set n      = 3;
        } else {
            set tmp[0] = ((c >> 18) | 240) as u8;
            set tmp[1] = (((c >> 12) & 63) | 128) as u8;
            set tmp[2] = (((c >> 6) & 63) | 128) as u8;
            set tmp[3] = ((c & 63) | 128) as u8;
            set n      = 4;
        };
        return w.write_all[bitcast[addr[tmp[0]], i64], n];
    };
}

// s in a field of wid bytes, padded with padc; left_align puts the text first
func write_padded[w: writer::writer, s: str, wid: i64, padc: u8, left_align: bool] return[i64!errors::CoreError] {
    expr n       = s.len as i64;
    mut gap: i64 = 0;
    if[wid > n] {
        set gap = wid - n;
    };
    mut total: i64 = 0;
    if[!left_align] {
        set total += w.repeat[padc, gap]?;
    };
    set total += w.write_str[s]?;
    if[left_align] {
        set total += w.repeat[padc, gap]?;
    };
    return Ok[total];
}

// v right-aligned in wid columns
func write_i64_padded[w: writer::writer, v: i64, wid: i64, padc: u8] return[i64!errors::CoreError] {
    @unsafe {
        mut tmp: array[u8, 24];
        mut view: mut slice[u8] = tmp[..];
        expr n                  = write_digits_i64[view, v];
        expr text               = view_str[bitcast[addr[tmp[0]], i64], n];
        return write_padded[w, text, wid, padc, false];
    };
}

// v's decimal text at the start of buf: the length (buf holds at least 21)
func write_digits_i64[buf: mut slice[u8], v: i64] return[i64] {
    mut tmp: array[u8, 24];
    mut tv: mut slice[u8] = tmp[..];
    expr start            = u64_digits[tv, integers::unsigned_abs[v]];
    mut o: i64            = 0;
    if[v < 0] {
        set buf[0] = 45;
        set o      = 1;
    };
    mut k = start;
    limit[k < 24][k += 1] {
        set buf[o] = tmp[k];
        set o += 1;
    };
    return o;
}

// unsafe: integer address parameter 'at' has no typed provenance
internal @unsafe func view_str[at: i64, n: i64] return[str] {
    return view[bitcast[at, ptr[u8]], n] as str;
}

// ---- floating point -----------------------------------------------------------------------------------

func pow10[n: i64] return[i64] {
    mut p: i64 = 1;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set p = p * 10;
    };
    return p;
}

// x with prec digits after the point (0..9), rounded to nearest; NaN and
// infinity by name; magnitudes of 1e18 and up in scientific form (d.ddde+NN)
func write_f64[w: writer::writer, x: f64, prec: i64] return[i64!errors::CoreError] {
    if[math::is_nan[x]] {
        return w.write_str["nan"];
    };
    mut p = prec;
    if[p < 0] {
        set p = 0;
    };
    if[p > 9] {
        set p = 9;
    };
    mut total: i64 = 0;
    mut a          = x;
    if[math::signbit[x]] {
        set total += w.write_str["-"]?;
        set a = 0.0 - x;
    };
    if[math::is_inf[a]] {
        set total += w.write_str["inf"]?;
        return Ok[total];
    };
    if[a >= 1.0e18] {
        mut m      = a;
        mut e: i64 = 0;
        limit[m >= 10.0] {
            set m = m / 10.0;
            set e += 1;
        };
        set total += write_f64[w, m, p]?;
        set total += w.write_str["e+"]?;
        set total += write_i64[w, e]?;
        return Ok[total];
    };
    expr scale = pow10[p];
    mut ip     = math::trunc[a];
    mut fr     = math::round[(a - ip) * (scale as f64)] as[truncate, i64];
    if[fr >= scale] {
        set ip = ip + 1.0;
        set fr = fr - scale;
    };
    set total += write_u64[w, ip as[truncate, i64] as u64]?;
    if[p > 0] {
        set total += w.write_str["."]?;
        set total += write_i64_padded[w, fr, p, 48]?;
    };
    return Ok[total];
}
