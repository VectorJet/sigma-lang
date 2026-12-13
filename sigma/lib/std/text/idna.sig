/*
 * std/text/idna — internationalised domain names: UTS #46 processing
 * (non-transitional, UseSTD3ASCIIRules, CheckHyphens, CheckBidi,
 * CheckJoiners, VerifyDnsLength), RFC 3492 Punycode, NFC normalisation and
 * the UTS #46 per-code-point mapping (usable as a case fold).
 *
 *   mut a: array[u8, 256];
 *   expr n = idna::to_ascii["Bücher.Example", a[..]]?;   // "xn--bcher-kva.example"
 *
 * Tables come from Unicode 16.0.0 (std::text::idna_tables, generated).
 * VerifyDnsLength rejects a trailing root dot; strip it first for host names.
 * Fixed caller buffers bound everything: a host name is at most 253 octets
 * in A-label form and 256 code points while processing.
 */

mode[functional];

use[std::text::idna_tables as tab];
use[std::core::strings];

errset IdnaError {
    // a disallowed code point, or STD3 ASCII outside [a-z0-9-.]
    Disallowed;
    // bad Punycode in an xn-- label
    Punycode;
    // a label fails the UTS #46 validity criteria (hyphens, marks, NFC)
    InvalidLabel;
    // the Bidi rule (RFC 5893)
    Bidi;
    // ContextJ (ZWJ / ZWNJ) rules (RFC 5892 Appendix A)
    Joiner;
    // empty label, label over 63 or name over 253 octets
    Length;
    // invalid UTF-8 input or a fixed buffer is too small
    Encoding;
}

const MAX_CP: i64 = 256;

// ───────────────────────── table lookup ─────────────────────────

// the packed tables (big-endian, see idna_tables)
private func u8_at[t: str, i: i64] return[u8] { return (t as slice[u8])[i]; }
private func u32_at[t: str, i: i64] return[u32] {
    expr b = t as slice[u8];
    expr k = i * 4;
    return ((b[k] as u32) << 24) | ((b[k + 1] as u32) << 16) | ((b[k + 2] as u32) << 8) | (b[k + 3] as u32);
}

private func u64_at[t: str, i: i64] return[u64] {
    return ((u32_at[t, i * 2] as u64) << 32) | (u32_at[t, i * 2 + 1] as u64);
}

private func count32[t: str] return[i64] { return strings::len[t] / 4; }

// the last index with starts[i] <= cp
private func find_u32[starts: str, cp: u32] return[i64] {
    mut lo: i64 = 0;
    mut hi: i64 = count32[starts] - 1;
    limit[lo < hi] {
        expr mid = (lo + hi + 1) / 2;
        if[u32_at[starts, mid] <= cp] { set lo = mid; } else { set hi = mid - 1; };
    };
    return lo;
}

func ccc[cp: u32] return[u8] { return u8_at[tab::CCC_VAL, find_u32[tab::CCC_START, cp]]; }
func is_mark[cp: u32] return[bool] { return u8_at[tab::MARK_VAL, find_u32[tab::MARK_START, cp]] != 0; }
// 1 L, 2 R, 3 AL, 4 AN, 5 EN, 6 ES, 7 CS, 8 ET, 9 ON, 10 BN, 11 NSM, 12 other, 0 unlisted (L)
private func bidi[cp: u32] return[u8] {
    expr v = u8_at[tab::BIDI_VAL, find_u32[tab::BIDI_START, cp]];
    if[v == 0] { return 1; };
    return v;
}

// 1 D, 2 L, 3 R, 4 T, 5 C, 0 U
private func joining[cp: u32] return[u8] { return u8_at[tab::JT_VAL, find_u32[tab::JT_START, cp]]; }

// UTS #46 status: 0 valid, 1 ignored, 2 mapped, 4 disallowed
private func map_info[cp: u32] return[u32] {
    return u32_at[tab::MAP_INFO, find_u32[tab::MAP_START, cp]];
}

/*
 * The UTS #46 mapping of one code point into out: valid and disallowed code
 * points map to themselves, ignored ones to nothing. Returns the count or
 * -1 when out is too small. (This is NFKC_Casefold-like, so it also serves
 * as a case fold for RFC 4518 string preparation.)
 */
func case_fold[cp: u32, out: mut slice[u32]] return[i64] {
    if[cp > 0x10ffff] { return 0 - 1; };
    expr info = map_info[cp];
    expr st   = info & 7;
    if[st == 1] { return 0; };
    if[st == 2] {
        expr len = ((info >> 3) & 31) as i64;
        expr off = (info >> 8) as i64;
        if[len > (out.len as i64)] { return 0 - 1; };
        over[i = 0 until (len as u64)] { set out[i] = u32_at[tab::MAP_POOL, off + (i as i64)]; };
        return len;
    };
    if[out.len < 1] { return 0 - 1; };
    set out[0] = cp;
    return 1;
}

// ───────────────────────────── UTF-8 ─────────────────────────────

// decode strict UTF-8 into code points; -1 when invalid or out is too small
func decode_utf8[v: slice[u8], out: mut slice[u32]] return[i64] {
    mut n: i64 = 0;
    mut i: u64 = 0;
    limit[i < v.len] {
        expr c        = v[i] as u32;
        mut cp: u32   = 0;
        mut need: u64 = 0;
        mut min: u32  = 0;
        if[c < 0x80] { set cp = c; }
        elif[c >= 0xc2 && c <= 0xdf] { set cp = c & 0x1f; set need = 1; set min = 0x80; }
        elif[c >= 0xe0 && c <= 0xef] { set cp = c & 0x0f; set need = 2; set min = 0x800; }
        elif[c >= 0xf0 && c <= 0xf4] { set cp = c & 0x07; set need = 3; set min = 0x10000; }
        else { return 0 - 1; };
        if[i + need >= v.len && need > 0] { return 0 - 1; };
        over[k = 1 until (need + 1)] {
            expr d = v[i + k] as u32;
            if[(d & 0xc0) != 0x80] { return 0 - 1; };
            set cp = (cp << 6) | (d & 0x3f);
        };
        if[need > 0 && (cp < min || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff))] { return 0 - 1; };
        if[n >= (out.len as i64)] { return 0 - 1; };
        set out[n] = cp;
        set n += 1;
        set i += need + 1;
    };
    return n;
}

// encode code points as UTF-8; -1 when out is too small
func encode_utf8[cps: slice[u32], out: mut slice[u8]] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until cps.len] {
        expr cp       = cps[i];
        mut need: i64 = 1;
        if[cp >= 0x80] { set need = 2; };
        if[cp >= 0x800] { set need = 3; };
        if[cp >= 0x10000] { set need = 4; };
        if[n + need > (out.len as i64)] { return 0 - 1; };
        if[need == 1] {
            set out[n] = cp as u8;
        } elif[need == 2] {
            set out[n]     = (0xc0 | (cp >> 6)) as u8;
            set out[n + 1] = (0x80 | (cp & 0x3f)) as u8;
        } elif[need == 3] {
            set out[n]     = (0xe0 | (cp >> 12)) as u8;
            set out[n + 1] = (0x80 | ((cp >> 6) & 0x3f)) as u8;
            set out[n + 2] = (0x80 | (cp & 0x3f)) as u8;
        } else {
            set out[n]     = (0xf0 | (cp >> 18)) as u8;
            set out[n + 1] = (0x80 | ((cp >> 12) & 0x3f)) as u8;
            set out[n + 2] = (0x80 | ((cp >> 6) & 0x3f)) as u8;
            set out[n + 3] = (0x80 | (cp & 0x3f)) as u8;
        };
        set n += need;
    };
    return n;
}

// ───────────────────────────── NFC ─────────────────────────────

const SBASE: u32  = 0xac00;
const LBASE: u32  = 0x1100;
const VBASE: u32  = 0x1161;
const TBASE: u32  = 0x11a7;
const LCOUNT: u32 = 19;
const VCOUNT: u32 = 21;
const TCOUNT: u32 = 28;
const NCOUNT: u32 = 588;
const SCOUNT: u32 = 11172;

private func decomp_index[cp: u32] return[i64] {
    mut lo: i64 = 0;
    mut hi: i64 = count32[tab::DECOMP_CP] - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        expr v   = u32_at[tab::DECOMP_CP, mid];
        if[v == cp] { return mid; };
        if[v < cp] { set lo = mid + 1; } else { set hi = mid - 1; };
    };
    return 0 - 1;
}

// full canonical decomposition of cp appended to out[n..]; new n or -1
private func decompose[cp: u32, out: mut slice[u32], n: i64] return[i64] {
    if[cp >= SBASE && cp < SBASE + SCOUNT] {
        expr s = cp - SBASE;
        if[n + 3 > (out.len as i64)] { return 0 - 1; };
        set out[n]     = LBASE + s / NCOUNT;
        set out[n + 1] = VBASE + (s % NCOUNT) / TCOUNT;
        expr t         = s % TCOUNT;
        if[t == 0] { return n + 2; };
        set out[n + 2] = TBASE + t;
        return n + 3;
    };
    expr k = decomp_index[cp];
    if[k < 0] {
        if[n >= (out.len as i64)] { return 0 - 1; };
        set out[n] = cp;
        return n + 1;
    };
    mut m = decompose[u32_at[tab::DECOMP_A, k], out, n];
    if[m < 0] { return 0 - 1; };
    expr b = u32_at[tab::DECOMP_B, k];
    if[b != 0] { set m = decompose[b, out, m]; };
    return m;
}

private func compose_pair[a: u32, b: u32] return[u32] {
    // Hangul LV and LVT
    if[a >= LBASE && a < LBASE + LCOUNT && b >= VBASE && b < VBASE + VCOUNT] {
        return SBASE + ((a - LBASE) * VCOUNT + (b - VBASE)) * TCOUNT;
    };
    if[a >= SBASE && a < SBASE + SCOUNT && ((a - SBASE) % TCOUNT) == 0 && b > TBASE && b < TBASE + TCOUNT] {
        return a + (b - TBASE);
    };
    expr key    = ((a as u64) << 21) | (b as u64);
    mut lo: i64 = 0;
    mut hi: i64 = strings::len[tab::COMP_KEY] / 8 - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        expr v   = u64_at[tab::COMP_KEY, mid];
        if[v == key] { return u32_at[tab::COMP_VAL, mid]; };
        if[v < key] { set lo = mid + 1; } else { set hi = mid - 1; };
    };
    return 0;
}

// Normalise cps[0 until n] to NFC in place; returns the new length or -1
// when the decomposed form would not fit in MAX_CP code points.
func nfc[cps: mut slice[u32], n: i64] return[i64] {
    mut d: array[u32, 512];
    mut m: i64 = 0;
    over[i = 0 until (n as u64)] {
        set m = decompose[cps[i], d[..], m];
        if[m < 0] { return 0 - 1; };
    };
    // canonical ordering (stable insertion sort of each run of non-starters)
    mut i: i64 = 1;
    limit[i < m] {
        expr c = ccc[d[i]];
        if[c != 0] {
            mut j = i;
            limit[j > 0 && ccc[d[j - 1]] > c] {
                expr t       = d[j - 1];
                set d[j - 1] = d[j];
                set d[j]     = t;
                set j -= 1;
            };
        };
        set i += 1;
    };
    // canonical composition
    if[m == 0] { return 0; };
    mut starter: i64 = 0 - 1;
    if[ccc[d[0]] == 0] { set starter = 0; };
    mut last_cc: i64 = 0 - 1; // ccc of the last code point kept after the starter
    mut o: i64       = 1;
    mut k: i64       = 1;
    limit[k < m] {
        expr cp      = d[k];
        expr c       = ccc[cp] as i64;
        mut composed = false;
        if[starter >= 0 && (last_cc < 0 || last_cc < c)] {
            expr composite = compose_pair[d[starter], cp];
            if[composite != 0] {
                set d[starter] = composite;
                set composed   = true;
            };
        };
        if[!composed] {
            if[c == 0] { set starter = o; set last_cc = 0 - 1; } else { set last_cc = c; };
            set d[o] = cp;
            set o += 1;
        };
        set k += 1;
    };
    if[o > (cps.len as i64)] { return 0 - 1; };
    over[q = 0 until (o as u64)] { set cps[q] = d[q]; };
    return o;
}

// ─────────────────────────── Punycode ───────────────────────────

const BASE: i64         = 36;
const TMIN: i64         = 1;
const TMAX: i64         = 26;
const SKEW: i64         = 38;
const DAMP: i64         = 700;
const INITIAL_BIAS: i64 = 72;
const INITIAL_N: i64    = 128;
const MAXINT: i64       = 2147483647;

private func adapt[delta0: i64, numpoints: i64, first: bool] return[i64] {
    mut delta = delta0;
    if[first] { set delta = delta / DAMP; } else { set delta = delta / 2; };
    set delta += delta / numpoints;
    mut k: i64 = 0;
    limit[delta > ((BASE - TMIN) * TMAX) / 2] {
        set delta = delta / (BASE - TMIN);
        set k += BASE;
    };
    return k + ((BASE - TMIN + 1) * delta) / (delta + SKEW);
}

private func digit_value[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c as i64) - 22; };
    if[c >= 65 && c <= 90] { return (c as i64) - 65; };
    if[c >= 97 && c <= 122] { return (c as i64) - 97; };
    return BASE;
}

private func digit_char[d: i64] return[u8] {
    if[d < 26] { return (d + 97) as u8; };
    return (d + 22) as u8;
}

// RFC 3492 decode of `input` (without the xn-- prefix); -1 on error
func punycode_decode[input: slice[u8], out: mut slice[u32]] return[i64] {
    mut b: i64 = 0;
    over[j = 0 until input.len] {
        if[input[j] == 45] { set b = j as i64; };
        if[input[j] >= 128] { return 0 - 1; };
    };
    mut n_out: i64 = 0;
    over[j = 0 until (b as u64)] {
        if[n_out >= (out.len as i64)] { return 0 - 1; };
        set out[n_out] = input[j] as u32;
        set n_out += 1;
    };
    mut in_at = b;
    if[b > 0] { set in_at = b + 1; };
    mut n      = INITIAL_N;
    mut i: i64 = 0;
    mut bias   = INITIAL_BIAS;
    limit[in_at < (input.len as i64)] {
        expr oldi  = i;
        mut w: i64 = 1;
        mut k      = BASE;
        limit {
            if[in_at >= (input.len as i64)] { return 0 - 1; };
            expr dg = digit_value[input[in_at]];
            set in_at += 1;
            if[dg >= BASE || dg > (MAXINT - i) / w] { return 0 - 1; };
            set i += dg * w;
            mut t = k - bias;
            if[t < TMIN] { set t = TMIN; };
            if[t > TMAX] { set t = TMAX; };
            if[dg < t] { break; };
            if[w > MAXINT / (BASE - t)] { return 0 - 1; };
            set w *= BASE - t;
            set k += BASE;
        };
        set bias = adapt[i - oldi, n_out + 1, oldi == 0];
        if[i / (n_out + 1) > MAXINT - n] { return 0 - 1; };
        set n += i / (n_out + 1);
        set i = i % (n_out + 1);
        if[n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff) || n < 128] { return 0 - 1; };
        if[n_out >= (out.len as i64)] { return 0 - 1; };
        mut q = n_out;
        limit[q > i] { set out[q] = out[q - 1]; set q -= 1; };
        set out[i] = n as u32;
        set n_out += 1;
        set i += 1;
    };
    return n_out;
}

// RFC 3492 encode (no prefix); -1 when out is too small
func punycode_encode[input: slice[u32], out: mut slice[u8]] return[i64] {
    mut o: i64 = 0;
    over[j = 0 until input.len] {
        if[input[j] < 128] {
            if[o >= (out.len as i64)] { return 0 - 1; };
            set out[o] = input[j] as u8;
            set o += 1;
        };
    };
    expr b = o;
    mut h  = o;
    if[b > 0] {
        if[o >= (out.len as i64)] { return 0 - 1; };
        set out[o] = 45;
        set o += 1;
    };
    mut n          = INITIAL_N;
    mut delta: i64 = 0;
    mut bias       = INITIAL_BIAS;
    limit[h < (input.len as i64)] {
        mut m: i64 = MAXINT;
        over[j = 0 until input.len] {
            expr c = input[j] as i64;
            if[c >= n && c < m] { set m = c; };
        };
        set delta += (m - n) * (h + 1);
        set n = m;
        over[j = 0 until input.len] {
            expr c = input[j] as i64;
            if[c < n] { set delta += 1; };
            if[c == n] {
                mut q = delta;
                mut k = BASE;
                limit {
                    mut t = k - bias;
                    if[t < TMIN] { set t = TMIN; };
                    if[t > TMAX] { set t = TMAX; };
                    if[q < t] { break; };
                    if[o >= (out.len as i64)] { return 0 - 1; };
                    set out[o] = digit_char[t + (q - t) % (BASE - t)];
                    set o += 1;
                    set q = (q - t) / (BASE - t);
                    set k += BASE;
                };
                if[o >= (out.len as i64)] { return 0 - 1; };
                set out[o] = digit_char[q];
                set o += 1;
                set bias  = adapt[delta, h + 1, h == b];
                set delta = 0;
                set h += 1;
            };
        };
        set delta += 1;
        set n += 1;
    };
    return o;
}

// ───────────────────────── UTS #46 ToASCII ─────────────────────────

private func is_rtl_class[c: u8] return[bool] { return c == 2 || c == 3 || c == 4; }

// RFC 5893 §2 for one label
private func bidi_ok[l: slice[u32]] return[bool] {
    if[l.len == 0] { return true; };
    expr first = bidi[l[0]];
    if[first != 1 && first != 2 && first != 3] { return false; };
    // the last non-NSM code point
    mut e: i64 = (l.len as i64) - 1;
    limit[e > 0 && bidi[l[e]] == 11] { set e -= 1; };
    expr last = bidi[l[e]];
    if[first == 1] {
        over[i = 0 until l.len] {
            expr c = bidi[l[i]];
            if[c != 1 && c != 5 && c != 6 && c != 7 && c != 8 && c != 9 && c != 10 && c != 11] { return false; };
        };
        return last == 1 || last == 5;
    };
    mut has_en = false;
    mut has_an = false;
    over[i = 0 until l.len] {
        expr c = bidi[l[i]];
        if[c == 1 || c == 12] { return false; };
        if[c == 5] { set has_en = true; };
        if[c == 4] { set has_an = true; };
    };
    if[has_en && has_an] { return false; };
    return last == 2 || last == 3 || last == 5 || last == 4;
}

// RFC 5892 Appendix A.1 / A.2
private func joiners_ok[l: slice[u32]] return[bool] {
    over[i = 0 until l.len] {
        expr cp = l[i];
        if[cp == 0x200c || cp == 0x200d] {
            if[i > 0 && ccc[l[i - 1]] == 9] { continue; };
            if[cp == 0x200d] { return false; };
            // (L|D) T* ZWNJ T* (R|D)
            mut j = (i as i64) - 1;
            limit[j >= 0 && joining[l[j]] == 4] { set j -= 1; };
            if[j < 0] { return false; };
            expr before = joining[l[j]];
            if[before != 2 && before != 1] { return false; };
            mut k = (i as i64) + 1;
            limit[k < (l.len as i64) && joining[l[k]] == 4] { set k += 1; };
            if[k >= (l.len as i64)] { return false; };
            expr after = joining[l[k]];
            if[after != 3 && after != 1] { return false; };
        };
    };
    return true;
}

// UTS #46 §4.1 validity criteria (non-transitional, CheckHyphens, STD3)
private func label_valid[l: slice[u32], from_punycode: bool] return[IdnaError!IdnaError] {
    expr n = l.len;
    if[n == 0] { return Ok[IdnaError.Length]; };
    // 1. NFC
    mut tmp: array[u32, 256];
    over[i = 0 until n] { set tmp[i] = l[i]; };
    expr m = nfc[tmp[..], n as i64];
    if[m != (n as i64)] { return Err[IdnaError.InvalidLabel]; };
    over[i = 0 until n] { if[tmp[i] != l[i]] { return Err[IdnaError.InvalidLabel]; }; };
    // 2. hyphens
    if[n >= 4 && l[2] == 45 && l[3] == 45] { return Err[IdnaError.InvalidLabel]; };
    if[l[0] == 45 || l[n - 1] == 45] { return Err[IdnaError.InvalidLabel]; };
    // 5. leading combining mark
    if[is_mark[l[0]]] { return Err[IdnaError.InvalidLabel]; };
    // 4, 6. no FULL STOP; each code point valid
    over[i = 0 until n] {
        expr cp = l[i];
        if[cp == 46] { return Err[IdnaError.InvalidLabel]; };
        if[cp < 128] {
            if[!((cp >= 97 && cp <= 122) || (cp >= 48 && cp <= 57) || cp == 45)] {
                return Err[IdnaError.Disallowed];
            };
        } elif[(map_info[cp] & 7) != 0] {
            return Err[IdnaError.Disallowed];
        };
    };
    return Ok[IdnaError.Length];
}

// Convert a host name to its A-label form (lower case, xn-- labels for
// non-ASCII). A trailing root dot is kept. Returns the length written.
func to_ascii[input: str, out: mut slice[u8]] return[i64!IdnaError] {
    mut raw: array[u32, 256];
    expr nr = decode_utf8[input as slice[u8], raw[..]];
    if[nr < 0] { return Err[IdnaError.Encoding]; };
    // 1. map
    mut cps: array[u32, 256];
    mut n: i64 = 0;
    over[i = 0 until (nr as u64)] {
        expr cp = raw[i];
        expr st = map_info[cp] & 7;
        if[st == 4] { return Err[IdnaError.Disallowed]; };
        expr k = case_fold[cp, cps[(n as u64) until 256]];
        if[k < 0] { return Err[IdnaError.Encoding]; };
        set n += k;
    };
    // 2. normalise
    set n = nfc[cps[..], n];
    if[n < 0] { return Err[IdnaError.Encoding]; };
    // 3. labels: convert xn-- labels to Unicode for validation
    mut labels: array[u32, 512];
    mut lstart: array[i64, 128];
    mut llen: array[i64, 128];
    mut lpuny: array[bool, 128];
    mut nl: i64      = 0;
    mut total: i64   = 0;
    mut s: i64       = 0;
    mut rtl          = false;
    mut trailing_dot = false;
    limit[s <= n] {
        mut e = s;
        limit[e < n && cps[e] != 46] { set e += 1; };
        if[e == n && s == n && nl > 0] { set trailing_dot = true; break; };
        if[nl >= 128] { return Err[IdnaError.Length]; };
        expr lab       = cps[(s as u64) until (e as u64)];
        set lstart[nl] = total;
        set lpuny[nl]  = false;
        if[lab.len >= 4 && lab[0] == 120 && lab[1] == 110 && lab[2] == 45 && lab[3] == 45] {
            mut ascii: array[u8, 256];
            over[i = 4 until lab.len] {
                if[lab[i] >= 128] { return Err[IdnaError.Punycode]; };
                set ascii[i - 4] = lab[i] as u8;
            };
            if[lab.len == 4] { return Err[IdnaError.Punycode]; };
            expr dn = punycode_decode[ascii[0 until (lab.len - 4)], labels[(total as u64) until 512]];
            if[dn <= 0] { return Err[IdnaError.Punycode]; };
            mut all_ascii = true;
            over[i = 0 until (dn as u64)] { if[labels[(total as u64) + i] >= 128] { set all_ascii = false; }; };
            if[all_ascii] { return Err[IdnaError.Punycode]; };
            set llen[nl]  = dn;
            set lpuny[nl] = true;
        } else {
            if[total + (lab.len as i64) > 512] { return Err[IdnaError.Length]; };
            over[i = 0 until lab.len] { set labels[(total as u64) + i] = lab[i]; };
            set llen[nl] = lab.len as i64;
        };
        expr view = labels[(total as u64) until ((total + llen[nl]) as u64)];
        match label_valid[view, lpuny[nl]] {
            Ok[x] => {
                if[view.len == 0] { return Err[IdnaError.Length]; };
            },
            Err[x] => { return Err[x]; },
        };
        over[i = 0 until view.len] { if[is_rtl_class[bidi[view[i]]]] { set rtl = true; }; };
        if[!joiners_ok[view]] { return Err[IdnaError.Joiner]; };
        set total += llen[nl];
        set nl += 1;
        set s = e + 1;
        if[e == n] { break; };
    };
    if[nl == 0] { return Err[IdnaError.Length]; };
    if[rtl] {
        over[k = 0 until (nl as u64)] {
            if[!bidi_ok[labels[(lstart[k] as u64) until ((lstart[k] + llen[k]) as u64)]]] {
                return Err[IdnaError.Bidi];
            };
        };
    };
    // 4. emit
    mut o: i64 = 0;
    over[k = 0 until (nl as u64)] {
        expr view = labels[(lstart[k] as u64) until ((lstart[k] + llen[k]) as u64)];
        if[k > 0] {
            if[o >= (out.len as i64)] { return Err[IdnaError.Encoding]; };
            set out[o] = 46;
            set o += 1;
        };
        expr label_at = o;
        mut ascii     = true;
        over[i = 0 until view.len] { if[view[i] >= 128] { set ascii = false; }; };
        if[ascii] {
            over[i = 0 until view.len] {
                if[o >= (out.len as i64)] { return Err[IdnaError.Encoding]; };
                set out[o] = view[i] as u8;
                set o += 1;
            };
        } else {
            if[o + 4 > (out.len as i64)] { return Err[IdnaError.Encoding]; };
            set out[o] = 120; set out[o + 1] = 110; set out[o + 2] = 45; set out[o + 3] = 45;
            set o += 4;
            expr w = punycode_encode[view, out[(o as u64) until out.len]];
            if[w < 0] { return Err[IdnaError.Encoding]; };
            set o += w;
        };
        if[o - label_at > 63 || o == label_at] { return Err[IdnaError.Length]; };
    };
    // VerifyDnsLength: no empty label, including a trailing root label
    // (strip a root dot before calling, as host-name comparison does)
    if[o > 253 || trailing_dot] { return Err[IdnaError.Length]; };
    return Ok[o];
}
