/*
 * std/uuid — RFC 9562 UUIDs: random v4, time-ordered v7, and the canonical
 * 8-4-4-4-12 text form.
 *
 *   expr id = uuid::v7[]?;
 *   mut buf: array[u8, 36];
 *   uuid::format[id, buf[..]];            // "0191e7b2-...-..."
 *   expr back = uuid::parse[buf[..] as str]?;
 *
 * v7 puts the Unix time in milliseconds in the first 48 bits, so ids sort
 * by creation time; the rest is random. Bytes come from std::crypto::random.
 */

mode[functional];

use[std::crypto::random];
use[std::time::clock];

store Uuid {
    mut bytes: array[u8, 16];
}

errset UuidError {
    NoRandom;
    BadText;
}

const NIL_TEXT: str = "00000000-0000-0000-0000-000000000000";

func nil[] return[Uuid] {
    mut u = Uuid[bytes = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]];
    return u;
}

private func stamp[u: Uuid, version: u8] return[Uuid] {
    mut r          = u;
    set r.bytes[6] = (r.bytes[6] & 15) | (version << 4);
    set r.bytes[8] = (r.bytes[8] & 63) | 128;
    return r;
}

// a random (version 4) UUID
func v4[] return[Uuid!UuidError] {
    mut u = nil[];
    match random::fill[u.bytes[..]] {
        Ok[n] => {},
        Err[e] => { return Err[UuidError.NoRandom]; },
    };
    return Ok[stamp[u, 4]];
}

// a time-ordered (version 7) UUID for the given Unix milliseconds
func v7_at[ms: i64] return[Uuid!UuidError] {
    mut u = nil[];
    match random::fill[u.bytes[6 until 16]] {
        Ok[n] => {},
        Err[e] => { return Err[UuidError.NoRandom]; },
    };
    over[i = 0 until 6] {
        set u.bytes[i] = ((ms >> (40 - 8 * (i as i64))) & 255) as u8;
    };
    return Ok[stamp[u, 7]];
}

// a time-ordered (version 7) UUID for now
func v7[] return[Uuid!UuidError] {
    return v7_at[clock::now_ms[]];
}

func version[u: Uuid] return[i64] {
    return (u.bytes[6] >> 4) as i64;
}

// the Unix milliseconds of a v7 UUID
func v7_ms[u: Uuid] return[i64] {
    mut ms: i64 = 0;
    over[i = 0 until 6] {
        set ms = (ms << 8) | (u.bytes[i] as i64);
    };
    return ms;
}

func equal[a: Uuid, b: Uuid] return[bool] {
    over[i = 0 until 16] {
        if[a.bytes[i] != b.bytes[i]] {
            return false;
        };
    };
    return true;
}

const HEX: str = "0123456789abcdef";

private func dash_at[i: i64] return[bool] {
    return i == 8 || i == 13 || i == 18 || i == 23;
}

// the lowercase 36-byte text form into out (at least 36 bytes); 36, or -1
func format[u: Uuid, out: mut slice[u8]] return[i64] {
    if[out.len < 36] {
        return 0 - 1;
    };
    mut o: i64 = 0;
    over[i = 0 until 16] {
        if[dash_at[o]] {
            set out[o] = 45;
            set o += 1;
        };
        expr b         = u.bytes[i];
        set out[o]     = HEX[(b >> 4) as i64];
        set out[o + 1] = HEX[(b & 15) as i64];
        set o += 2;
    };
    return 36;
}

private func nibble[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c - 48) as i64; };
    if[c >= 97 && c <= 102] { return (c - 87) as i64; };
    if[c >= 65 && c <= 70] { return (c - 55) as i64; };
    return 0 - 1;
}

// the 8-4-4-4-12 form, either case
func parse[s: str] return[Uuid!UuidError] {
    if[s.len != 36] {
        return Err[UuidError.BadText];
    };
    mut u      = nil[];
    mut o: i64 = 0;
    mut i: i64 = 0;
    limit[i < 36] {
        if[dash_at[i]] {
            if[s[i] != 45] {
                return Err[UuidError.BadText];
            };
            set i += 1;
            continue;
        };
        expr hi = nibble[s[i]];
        expr lo = nibble[s[i + 1]];
        if[hi < 0 || lo < 0] {
            return Err[UuidError.BadText];
        };
        set u.bytes[o] = ((hi << 4) | lo) as u8;
        set o += 1;
        set i += 2;
    };
    return Ok[u];
}
