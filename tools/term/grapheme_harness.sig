/*
 * term::text's grapheme segmentation against Unicode's GraphemeBreakTest
 * (tests/harness/term.sig): stdin is tests/integration/term/grapheme_vectors.txt,
 * per line code points in hex, `;`, and the code point indexes where
 * clusters start.
 */
use[std::io];
use[std::io::reader];
use[std::alloc::heap];
use[term::text];

func buffer[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[n] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    };
}

func put[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a + i, rawptr], u8] = (v & 255) as u8;
    };
}

// UTF-8 of cp at a + at; the new end
func encode[a: i64, at: i64, cp: i64] return[i64] {
    if[cp < 128] {
        put[a, at, cp];
        return at + 1;
    };
    if[cp < 2048] {
        put[a, at, 192 | (cp >> 6)];
        put[a, at + 1, 128 | (cp & 63)];
        return at + 2;
    };
    if[cp < 65536] {
        put[a, at, 224 | (cp >> 12)];
        put[a, at + 1, 128 | ((cp >> 6) & 63)];
        put[a, at + 2, 128 | (cp & 63)];
        return at + 3;
    };
    put[a, at, 240 | (cp >> 18)];
    put[a, at + 1, 128 | ((cp >> 12) & 63)];
    put[a, at + 2, 128 | ((cp >> 6) & 63)];
    put[a, at + 3, 128 | (cp & 63)];
    return at + 4;
}

func hex_val[c: i64] return[i64] {
    if[c >= 97] {
        return c - 87;
    };
    if[c >= 65] {
        return c - 55;
    };
    return c - 48;
}

func main[] return[i64] {
    @unsafe {
        expr cap            = 1048576;
        expr all            = buffer[cap];
        expr r              = reader::stdin[];
        mut total: i64 = 0;
        limit[total < cap] {
            match r.read_some[all + total, cap - total] {
                Ok[k] => {
                    if[k == 0] {
                        break;
                    };
                    set total += k;
                },
                Err[e] => { break; },
            };
        };
        expr t   = view[bitcast[all, ptr[u8]], total] as str;
        expr buf = buffer[256];
        mut offs: array[i64, 64]; // the byte offset of each code point
        mut at: i64    = 0;
        mut cases: i64 = 0;
        mut ok: i64    = 0;
        limit[at < total] {
            mut e = at;
            limit[e < total && t[e] != 10][e += 1] {
            };
            expr line = t[(at as u64) until (e as u64)];
            set at    = e + 1;
            // the code points
            mut i: i64   = 0;
            mut n: i64   = 0;
            mut len: i64 = 0;
            limit[i < (line.len as i64) && line[i] != 59] {
                if[line[i] == 32] {
                    set i += 1;
                    continue;
                };
                mut cp: i64 = 0;
                limit[i < (line.len as i64) && line[i] != 32][i += 1] {
                    set cp = cp * 16 + hex_val[line[i] as i64];
                };
                set offs[n] = len;
                set len     = encode[buf, len, cp];
                set n += 1;
            };
            // the expected starts, as a bit per code point
            mut want: i64 = 0;
            set i += 1;
            limit[i < (line.len as i64)] {
                if[line[i] == 32] {
                    set i += 1;
                    continue;
                };
                mut k: i64 = 0;
                limit[i < (line.len as i64) && line[i] != 32][i += 1] {
                    set k = k * 10 + (line[i] as i64) - 48;
                };
                set want = want | (1 << k);
            };
            // what cluster_end makes of it
            expr s            = view[bitcast[buf, ptr[u8]], len] as str;
            mut got: i64 = 0;
            mut b: i64   = 0;
            limit[b < len] {
                mut k: i64 = 0;
                limit[k < n && offs[k] != b][k += 1] {
                };
                set got = got | (1 << k);
                set b   = text::cluster_end[s, b];
            };
            set cases += 1;
            if[got == want] {
                set ok += 1;
            } else {
                io::print["MISMATCH ", line, "  got starts mask ", got, "\n"];
            };
        };
        io::print["grapheme break tests: ", ok, "/", cases, "\n"];
        if[ok != cases] {
            return 1;
        };
        return 0;
    };
}
