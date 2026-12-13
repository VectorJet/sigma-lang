/*
 * term::input against opentui's parser (tests/harness/term.sig). Reads
 * pairs of lines on stdin, a vector and opentui's events for it (written by
 * tools/term/gen_input_vectors.sigs), runs each vector through term::input as
 * tools/term/input_oracle.zig ran opentui's parser, prints the same way, and
 * compares.
 */
use[std::io];
use[std::io::reader];
use[std::alloc::heap];
use[std::core::strings];
use[term::input];

// the output line, and the last event held back so a paste can join it
mut OUT: i64            = 0;
mut OUT_LEN: i64        = 0;
mut HAS_LAST: bool      = false;
mut LAST: array[i64, 8] = [0, 0, 0, 0, 0, 0, 0, 0];
mut LRAW: i64           = 0;
mut LRAW_LEN: i64       = 0;
mut LTEXT: i64          = 0;
mut LTEXT_LEN: i64      = 0;
mut EVENTS: i64         = 0;

func buffer[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[n] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    };
}

func byte_at[a: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[a + i, rawptr], u8] as i64;
    };
}

func put[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a + i, rawptr], u8] = (v & 255) as u8;
    };
}

func out_byte[c: i64] {
    @unsafe {
        put[OUT, OUT_LEN, c];
        set OUT_LEN += 1;
    };
}

func out_int[v: i64] {
    if[v >= 10] {
        out_int[v / 10];
    };
    out_byte[48 + v % 10];
}

func out_hex[a: i64, n: i64] {
    expr digits     = "0123456789abcdef";
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr b = byte_at[a, i];
        out_byte[digits[b >> 4] as i64];
        out_byte[digits[b & 15] as i64];
    };
}

func copy_to[dst: i64, at: i64, src: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        put[dst, at + i, byte_at[src, i]];
    };
}

// write the held event
func flush_last[] {
    @unsafe {
        if[!HAS_LAST] {
            return;
        };
        if[EVENTS > 0] {
            out_byte[32];
            out_byte[124];
            out_byte[32];
        };
        set EVENTS += 1;
        mut i: i64 = 0;
        limit[i < 8][i += 1] {
            out_int[LAST[i]];
            out_byte[44];
        };
        out_hex[LRAW, LRAW_LEN];
        out_byte[44];
        out_hex[LTEXT, LTEXT_LEN];
        set HAS_LAST = false;
    };
}

// take the sink's events, joining paste records
func collect[sp: noescape ptr[input::sink]] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < sp.count][i += 1] {
            if[sp.kind[i] == input::KIND_PASTE && HAS_LAST && LAST[0] == input::KIND_PASTE && (LAST[3] & input::FLAG_PASTE_END) == 0] {
                copy_to[LTEXT, LTEXT_LEN, sp.text_at[i], sp.text_len[i]];
                set LTEXT_LEN += sp.text_len[i];
                set LAST[3] = LAST[3] | sp.flags[i];
                continue;
            };
            flush_last[];
            set LAST[0] = sp.kind[i];
            set LAST[1] = sp.action[i];
            set LAST[2] = sp.mods[i];
            set LAST[3] = sp.flags[i];
            set LAST[4] = sp.code[i];
            set LAST[5] = sp.base_code[i];
            set LAST[6] = sp.x[i];
            set LAST[7] = sp.y[i];
            copy_to[LRAW, 0, sp.raw_at[i], sp.raw_len[i]];
            set LRAW_LEN = sp.raw_len[i];
            copy_to[LTEXT, 0, sp.text_at[i], sp.text_len[i]];
            set LTEXT_LEN = sp.text_len[i];
            set HAS_LAST  = true;
        };
    };
}

func hex_val[c: i64] return[i64] {
    if[c >= 97] {
        return c - 87;
    };
    return c - 48;
}

// run one vector into OUT
func run[line: str, pp: noescape ptr[input::parser], sp: noescape ptr[input::sink], bytes: i64] {
    @unsafe {
        set OUT_LEN       = 0;
        set EVENTS        = 0;
        set HAS_LAST      = false;
        mut now: i64 = 1000000000;
        expr n            = line.len as i64;
        // the expectation bits
        mut i: i64    = 0;
        mut bits: i64 = 0;
        limit[i < n && line[i] != 32][i += 1] {
            set bits = bits * 10 + (line[i] as i64) - 48;
        };
        pp.set_expect[bits];
        limit[i < n] {
            set i += 1;
            mut len: i64 = 0;
            if[line[i] == 84] {
                set now += 100000000;
                set i += 1;
            } else {
                limit[i < n && line[i] != 32][i += 2] {
                    put[bytes, len, hex_val[line[i] as i64] * 16 + hex_val[line[i + 1] as i64]];
                    set len += 1;
                };
            };
            mut off: i64 = 0;
            limit {
                sp.clear[];
                expr used = pp.feed[bytes + off, len - off, now, sp];
                collect[sp];
                set off += used;
                if[off >= len] {
                    break;
                };
            };
        };
        flush_last[];
    };
}

// all of stdin
func slurp[] return[str] {
    @unsafe {
        expr cap        = 16777216;
        expr b          = buffer[cap];
        expr r          = reader::stdin[];
        mut n: i64 = 0;
        limit[n < cap] {
            match r.read_some[b + n, cap - n] {
                Ok[k] => {
                    if[k == 0] {
                        break;
                    };
                    set n += k;
                },
                Err[e] => { break; },
            };
        };
        return view[bitcast[b, ptr[u8]], n] as str;
    };
}

func main[] return[i64] {
    @unsafe {
        set OUT             = buffer[4194304];
        set LRAW            = buffer[65536];
        set LTEXT           = buffer[1048576];
        expr bytes          = buffer[65536];
        mut s          = input::sink_new[64, 65536];
        expr sp             = addr[s];
        expr all            = slurp[];
        expr total          = all.len as i64;
        mut at: i64    = 0;
        mut count: i64 = 0;
        mut ok: i64    = 0;
        mut shown: i64 = 0;
        limit[at < total] {
            // the vector, then what opentui made of it
            mut e1 = at;
            limit[e1 < total && all[e1] != 10][e1 += 1] {
            };
            mut e2 = e1 + 1;
            limit[e2 < total && all[e2] != 10][e2 += 1] {
            };
            expr vec      = all[(at as u64) until (e1 as u64)];
            mut wend = e2;
            if[wend > total] {
                set wend = total;
            };
            expr want = all[((e1 + 1) as u64) until (wend as u64)];
            set at    = e2 + 1;
            set count += 1;
            mut p = input::parser_new[];
            expr pp    = addr[p];
            run[vec, pp, sp, bytes];
            expr got = view[bitcast[OUT, ptr[u8]], OUT_LEN] as str;
            if[strings::equal[got, want]] {
                set ok += 1;
            } elif[shown < 8] {
                set shown += 1;
                io::print["MISMATCH ", vec, "\n  want ", want, "\n  got  ", got, "\n"];
            };
        };
        io::print["input vectors: ", ok, "/", count, "\n"];
        if[ok != count] {
            return 1;
        };
        return 0;
    };
}
