/*
 * std/crypto/password — password storage. hash picks a fresh salt, runs
 * the chosen memory-hard function, and writes a self-describing PHC string;
 * verify parses one back, recomputes and compares in constant time.
 *
 *   mut s: array[u8, password::MAX_LEN];
 *   expr n = password::hash[pw, password::defaults[], s[..], a]?;
 *   // s[0 until n] = "$argon2id$v=19$m=19456,t=2,p=1$<salt>$<hash>"
 *   if[password::verify[pw, stored, a]?] { ... }
 *   if[password::needs_rehash[stored, password::defaults[]]] { ... }
 *
 * Schemes and their strings:
 *   Argon2id / Argon2i / Argon2d   $argon2id$v=19$m=KiB,t=passes,p=lanes$salt$hash
 *   Scrypt                         $scrypt$ln=log2(N),r=R,p=P$salt$hash
 *   Pbkdf2Sha256 / Pbkdf2Sha512    $pbkdf2-sha256$i=iterations$salt$hash
 * salt and hash are base64 (standard alphabet, no padding). defaults[] is
 * Argon2id with the OWASP 2023 minimum (19 MiB, 2 passes, 1 lane).
 */

mode[functional];

use[std::alloc::allocator];
use[std::core::strings];
use[std::crypto::argon2];
use[std::crypto::scrypt];
use[std::crypto::pbkdf2];
use[std::crypto::hash as digest];
use[std::crypto::base64];
use[std::crypto::salt as salts];
use[std::crypto::ct];
use[std::crypto::error];

const MAX_LEN: i64 = 256;

store[enum] Scheme {
    Argon2id;
    Argon2i;
    Argon2d;
    Scrypt;
    Pbkdf2Sha256;
    Pbkdf2Sha512;
}

store Options {
    mut scheme:     Scheme;
    mut t:          i64; // Argon2 passes
    mut m:          i64; // Argon2 KiB
    mut p:          i64; // Argon2 lanes, scrypt parallelism
    mut ln:         i64; // scrypt log2 N
    mut r:          i64; // scrypt block size
    mut iterations: i64; // PBKDF2
    mut salt_len:   i64;
    mut hash_len:   i64;
}

func defaults[] return[Options] {
    return Options[
        scheme = Scheme.Argon2id,
        t = 2,
        m = 19456,
        p = 1,
        ln = 17,
        r = 8,
        iterations = 600000,
        salt_len = 16,
        hash_len = 32,
    ];
}

func with_scheme[s: Scheme] return[Options] {
    mut o        = defaults[];
    set o.scheme = s;
    if[s == Scheme.Pbkdf2Sha512] {
        set o.iterations = 210000;
        set o.hash_len   = 64;
    };
    return o;
}

func scheme_id[s: Scheme] return[str] {
    return match s {
        Argon2id => "argon2id",
        Argon2i => "argon2i",
        Argon2d => "argon2d",
        Scrypt => "scrypt",
        Pbkdf2Sha256 => "pbkdf2-sha256",
        Pbkdf2Sha512 => "pbkdf2-sha512",
    };
}

// ---- writing -------------------------------------------------------------------------------------------------------

func put[out: mut slice[u8], at: i64, s: str] return[i64!error::CryptoError] {
    expr b = s as slice[u8];
    if[at + (b.len as i64) > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    over[i = 0 until b.len] {
        set out[(at as u64) + i] = b[i];
    };
    return Ok[at + (b.len as i64)];
}

func put_int[out: mut slice[u8], at: i64, v: i64] return[i64!error::CryptoError] {
    mut d: array[u8, 20];
    mut n: i64 = 0;
    mut x      = v;
    limit {
        set d[n] = (48 + x % 10) as u8;
        set n += 1;
        set x = x / 10;
        if[x == 0] {
            break;
        };
    };
    if[at + n > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    over[i = 0 until (n as u64)] {
        set out[(at as u64) + i] = d[(n as u64) - 1 - i];
    };
    return Ok[at + n];
}

func put_b64[out: mut slice[u8], at: i64, b: slice[u8]] return[i64!error::CryptoError] {
    if[at > (out.len as i64)] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    match base64::encode[b, out[(at as u64) until out.len], base64::Alphabet.StandardNoPad] {
        Ok[n] => { return Ok[at + n]; },
        Err[e] => { return Err[error::CryptoError.BufferTooSmall]; },
    };
}

// the parameter section of a PHC string for o, starting at at
func put_params[o: Options, out: mut slice[u8], at0: i64] return[i64!error::CryptoError] {
    mut at = put[out, at0, "$"]?;
    set at = put[out, at, scheme_id[o.scheme]]?;
    match o.scheme {
        Scrypt => {
            set at = put[out, at, "$ln="]?;
            set at = put_int[out, at, o.ln]?;
            set at = put[out, at, ",r="]?;
            set at = put_int[out, at, o.r]?;
            set at = put[out, at, ",p="]?;
            set at = put_int[out, at, o.p]?;
        },
        Pbkdf2Sha256 => {
            set at = put[out, at, "$i="]?;
            set at = put_int[out, at, o.iterations]?;
        },
        Pbkdf2Sha512 => {
            set at = put[out, at, "$i="]?;
            set at = put_int[out, at, o.iterations]?;
        },
        _ => {
            set at = put[out, at, "$v=19$m="]?;
            set at = put_int[out, at, o.m]?;
            set at = put[out, at, ",t="]?;
            set at = put_int[out, at, o.t]?;
            set at = put[out, at, ",p="]?;
            set at = put_int[out, at, o.p]?;
        },
    };
    return Ok[at];
}

// the raw hash of password under o and salt
func derive[
    o: Options,
    password: slice[u8],
    sl: slice[u8],
    out: mut slice[u8],
    a: allocator::allocator,
] return[i64!error::CryptoError] {
    if[out.len < 4 || out.len > 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    expr none = "" as slice[u8];
    return match o.scheme {
        Argon2id => argon2::hash[
            argon2::Params[
                variant = argon2::Variant.Id,
                t = o.t,
                m = o.m,
                lanes = o.p,
            ],
            password,
            sl,
            none,
            none,
            out,
            a,
        ],
        Argon2i => argon2::hash[
            argon2::Params[
                variant = argon2::Variant.I,
                t = o.t,
                m = o.m,
                lanes = o.p,
            ],
            password,
            sl,
            none,
            none,
            out,
            a,
        ],
        Argon2d => argon2::hash[
            argon2::Params[
                variant = argon2::Variant.D,
                t = o.t,
                m = o.m,
                lanes = o.p,
            ],
            password,
            sl,
            none,
            none,
            out,
            a,
        ],
        Scrypt => scrypt_ln[o, password, sl, out, a],
        Pbkdf2Sha256 => pbkdf2::pbkdf2[digest::Algorithm.Sha256, password, sl, o.iterations, out],
        Pbkdf2Sha512 => pbkdf2::pbkdf2[digest::Algorithm.Sha512, password, sl, o.iterations, out],
    };
}

func scrypt_ln[
    o: Options,
    password: slice[u8],
    sl: slice[u8],
    out: mut slice[u8],
    a: allocator::allocator,
] return[i64!error::CryptoError] {
    if[o.ln < 1 || o.ln > 40] {
        return Err[error::CryptoError.InvalidArgument];
    };
    return scrypt::scrypt[password, sl, 1 << o.ln, o.r, o.p, out, a];
}

// hash with a given salt (tests, migrations); most callers want hash
func hash_with_salt[
    password: slice[u8],
    o: Options,
    sl: slice[u8],
    out: mut slice[u8],
    a: allocator::allocator,
] return[i64!error::CryptoError] {
    if[(sl.len as i64) < salts::MIN_LEN || (sl.len as i64) > salts::MAX_LEN] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut h: array[u8, 64];
    expr hl = o.hash_len as u64;
    if[o.hash_len < 4 || o.hash_len > 64] {
        return Err[error::CryptoError.InvalidArgument];
    };
    derive[o, password, sl, h[0 until hl], a]?;
    mut at = put_params[o, out, 0]?;
    set at = put[out, at, "$"]?;
    set at = put_b64[out, at, sl]?;
    set at = put[out, at, "$"]?;
    set at = put_b64[out, at, h[0 until hl]]?;
    ct::zero[h[..]];
    return Ok[at];
}

// a PHC string for password with a fresh random salt; returns its length
func hash[password: slice[u8], o: Options, out: mut slice[u8], a: allocator::allocator] return[i64!error::CryptoError] {
    if[o.salt_len < salts::MIN_LEN || o.salt_len > salts::MAX_LEN] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut sl: array[u8, 64];
    expr sn = o.salt_len as u64;
    salts::generate[sl[0 until sn]]?;
    return hash_with_salt[password, o, sl[0 until sn], out, a];
}

// ---- parsing -------------------------------------------------------------------------------------------------------

store Parsed {
    mut o:    Options;
    mut salt: array[u8, 64];
    mut slen: i64;
    mut hash: array[u8, 64];
    mut hlen: i64;
}

// value of key k in "a=1,b=2" (or -1)
func param[s: str, k: str] return[i64] {
    expr b     = s as slice[u8];
    expr kb    = k as slice[u8];
    mut i: i64 = 0;
    expr n     = b.len as i64;
    limit[i < n] {
        // one "key=value" item from i
        mut j = i;
        limit[j < n && b[j] != 44] {
            set j += 1;
        };
        expr item = b[(i as u64) until (j as u64)];
        if[item.len > kb.len && item[kb.len] == 61] {
            mut same = true;
            over[q = 0 until kb.len] {
                if[item[q] != kb[q]] {
                    set same = false;
                };
            };
            if[same] {
                mut v: i64 = 0;
                if[item.len == kb.len + 1 || item.len > kb.len + 11] {
                    return 0 - 1;
                };
                over[q = kb.len + 1 until item.len] {
                    expr c = item[q] as i64;
                    if[c < 48 || c > 57] {
                        return 0 - 1;
                    };
                    set v = v * 10 + c - 48;
                };
                return v;
            };
        };
        set i = j + 1;
    };
    return 0 - 1;
}

func parse[phc: str] return[Parsed!error::CryptoError] {
    expr b = phc as slice[u8];
    // field boundaries at '$'
    mut cut: array[i64, 8];
    mut nc: i64 = 0;
    over[i = 0 until b.len] {
        if[b[i] == 36] {
            if[nc == 8] {
                return Err[error::CryptoError.Malformed];
            };
            set cut[nc] = i as i64;
            set nc += 1;
        };
    };
    if[nc < 4 || cut[0] != 0] {
        return Err[error::CryptoError.Malformed];
    };
    expr id   = b[1 until (cut[1] as u64)] as str;
    mut o     = defaults[];
    mut found = false;
    expr all: array[
        Scheme,
        6,
    ] = [Scheme.Argon2id, Scheme.Argon2i, Scheme.Argon2d, Scheme.Scrypt, Scheme.Pbkdf2Sha256, Scheme.Pbkdf2Sha512];
    over[i = 0 until 6] {
        if[scheme_id[all[i]] == id] {
            set o.scheme = all[i];
            set found    = true;
        };
    };
    if[!found] {
        return Err[error::CryptoError.Malformed];
    };
    mut pf: i64   = 1; // index of the parameter field's '$'
    expr is_argon = o.scheme == Scheme.Argon2id || o.scheme == Scheme.Argon2i || o.scheme == Scheme.Argon2d;
    if[is_argon] {
        if[nc != 5] {
            return Err[error::CryptoError.Malformed];
        };
        expr ver = b[((cut[1] + 1) as u64) until (cut[2] as u64)] as str;
        if[ver != "v=19"] {
            return Err[error::CryptoError.Malformed];
        };
        set pf = 2;
    } elif[nc != 4] {
        return Err[error::CryptoError.Malformed];
    };
    expr ps = b[((cut[pf] + 1) as u64) until (cut[pf + 1] as u64)] as str;
    match o.scheme {
        Scrypt => {
            set o.ln = param[ps, "ln"];
            set o.r  = param[ps, "r"];
            set o.p  = param[ps, "p"];
            if[o.ln < 1 || o.r < 1 || o.p < 1] {
                return Err[error::CryptoError.Malformed];
            };
        },
        Pbkdf2Sha256 => {
            set o.iterations = param[ps, "i"];
            if[o.iterations < 1] { return Err[error::CryptoError.Malformed]; };
        },
        Pbkdf2Sha512 => {
            set o.iterations = param[ps, "i"];
            if[o.iterations < 1] { return Err[error::CryptoError.Malformed]; };
        },
        _ => {
            set o.m = param[ps, "m"];
            set o.t = param[ps, "t"];
            set o.p = param[ps, "p"];
            if[o.m < 1 || o.t < 1 || o.p < 1] {
                return Err[error::CryptoError.Malformed];
            };
        },
    };
    mut r       = Parsed[o = o, slen = 0, hlen = 0];
    expr sfield = b[((cut[pf + 1] + 1) as u64) until (cut[pf + 2] as u64)];
    expr hfield = b[((cut[pf + 2] + 1) as u64) until b.len];
    if[sfield.len > 86 || hfield.len > 86] {
        return Err[error::CryptoError.Malformed];
    };
    match base64::decode[sfield, r.salt[..], base64::Alphabet.StandardNoPad] {
        Ok[n] => { set r.slen = n; },
        Err[e] => { return Err[error::CryptoError.Malformed]; },
    };
    match base64::decode[hfield, r.hash[..], base64::Alphabet.StandardNoPad] {
        Ok[n] => { set r.hlen = n; },
        Err[e] => { return Err[error::CryptoError.Malformed]; },
    };
    if[r.hlen < 4] {
        return Err[error::CryptoError.Malformed];
    };
    set r.o.salt_len = r.slen;
    set r.o.hash_len = r.hlen;
    return Ok[r];
}

// does password match the PHC string? Malformed strings are an error, a
// wrong password is Ok[false]
func verify[password: slice[u8], phc: str, a: allocator::allocator] return[bool!error::CryptoError] {
    expr r = parse[phc]?;
    mut h: array[u8, 64];
    expr hl = r.hlen as u64;
    derive[r.o, password, r.salt[0 until (r.slen as u64)], h[0 until hl], a]?;
    expr ok = ct::eq[h[0 until hl], r.hash[0 until hl]];
    ct::zero[h[..]];
    return Ok[ok];
}

// true when phc was made with a different scheme or weaker parameters
// than o (re-hash on the next successful login)
func needs_rehash[phc: str, o: Options] return[bool] {
    match parse[phc] {
        Ok[r] => {
            expr p = r.o;
            if[p.scheme != o.scheme || r.hlen < o.hash_len || r.slen < o.salt_len] {
                return true;
            };
            return match o.scheme {
                Scrypt => p.ln < o.ln || p.r < o.r || p.p < o.p,
                Pbkdf2Sha256 => p.iterations < o.iterations,
                Pbkdf2Sha512 => p.iterations < o.iterations,
                _ => p.m < o.m || p.t < o.t,
            };
        },
        Err[e] => { return true; },
    };
}
