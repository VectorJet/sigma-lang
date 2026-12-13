// std::crypto MACs, KDFs and password hashing through std::test: RFC 4231
// HMAC, RFC 5869 HKDF, RFC 6070 PBKDF2, RFC 7914 scrypt, RFC 9106 Argon2,
// KMAC (SP 800-185 sample 4), PHC strings, salts and keys.
// flags: --test
// args: -q
// expect-out: test result: ok. 8 passed; 0 failed; 0 filtered out
use[std::alloc::heap];
use[std::crypto::hex];
use[std::crypto::hash];
use[std::crypto::hmac];
use[std::crypto::hkdf];
use[std::crypto::pbkdf2];
use[std::crypto::scrypt];
use[std::crypto::argon2];
use[std::crypto::kmac];
use[std::crypto::password];
use[std::crypto::salt];
use[std::crypto::key];
use[std::crypto::error];

func hx[d: slice[u8], want: str] {
    mut s: array[u8, 300];
    match hex::encode[d, s[..]] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, want]; },
        Err[e] => { test::check[false, "hex encode"]; },
    };
}

// Ok[want] (an error is never want)
func is_b[r: bool!error::CryptoError, want: bool] return[bool] {
    return match r {
        Ok[v] => v == want,
        Err[e] => false,
    };
}

func is_ok[r: i64!error::CryptoError] return[bool] {
    return match r {
        Ok[v] => true,
        Err[e] => false,
    };
}

func fail[what: str] {
    test::check[false, what];
}

func test_hmac[] {
    mut k: array[u8, 20];
    over[i = 0 until 20] {
        set k[i] = 0x0b;
    };
    mut d: array[u8, 64];
    hmac::hmac[hash::Algorithm.Sha256, k[..], "Hi There" as slice[u8], d[..]];
    hx[d[0 until 32], "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"];
    hmac::hmac[hash::Algorithm.Sha512, "Jefe" as slice[u8], "what do ya want for nothing?" as slice[u8], d[..]];
    hx[d[..], "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737"];
    test::check[hmac::verify[hash::Algorithm.Sha512, "Jefe" as slice[u8], "what do ya want for nothing?" as slice[u8], d[0 until 16]], "truncated tag"];
    set d[3] = d[3] ^^ 1;
    test::check[!hmac::verify[hash::Algorithm.Sha512, "Jefe" as slice[u8], "what do ya want for nothing?" as slice[u8], d[..]], "bad tag"];
}

func test_hkdf[] {
    mut ikm: array[u8, 22];
    over[i = 0 until 22] {
        set ikm[i] = 0x0b;
    };
    mut sl: array[u8, 13];
    mut info: array[u8, 10];
    over[i = 0 until 13] {
        set sl[i] = i as u8;
    };
    over[i = 0 until 10] {
        set info[i] = (0xf0 + i) as u8;
    };
    mut okm: array[u8, 42];
    match hkdf::hkdf[hash::Algorithm.Sha256, sl[..], ikm[..], info[..], okm[..]] {
        Ok[n] => { hx[okm[..], "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"]; },
        Err[e] => { fail["hkdf"]; },
    };
    mut big: array[u8, 8161];
    match hkdf::hkdf_expand[hash::Algorithm.Sha256, okm[0 until 32], info[..], big[..]] {
        Ok[n] => { fail["255 * HashLen exceeded"]; },
        Err[e] => {},
    };
}

func test_pbkdf2[] {
    mut d: array[u8, 25];
    match pbkdf2::pbkdf2[hash::Algorithm.Sha1, "password" as slice[u8], "salt" as slice[u8], 4096, d[0 until 20]] {
        Ok[n] => { hx[d[0 until 20], "4b007901b765489abead49d926f721d065a429c1"]; },
        Err[e] => { fail["pbkdf2"]; },
    };
    match pbkdf2::pbkdf2[hash::Algorithm.Sha1, "passwordPASSWORDpassword" as slice[u8], "saltSALTsaltSALTsaltSALTsaltSALTsalt" as slice[u8], 4096, d[..]] {
        Ok[n] => { hx[d[..], "3d2eec4fe41c849b80c8d83662c0e44a8b291a964cf2f07038"]; },
        Err[e] => { fail["pbkdf2 long"]; },
    };
}

func test_scrypt[] {
    mut d: array[u8, 64];
    match scrypt::scrypt["" as slice[u8], "" as slice[u8], 16, 1, 1, d[..], heap::default_allocator[]] {
        Ok[n] => { hx[d[..], "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906"]; },
        Err[e] => { fail["scrypt"]; },
    };
    match scrypt::scrypt["x" as slice[u8], "y" as slice[u8], 15, 1, 1, d[..], heap::default_allocator[]] {
        Ok[n] => { fail["n not a power of two"]; },
        Err[e] => {},
    };
}

// RFC 9106 5.1-5.3: password 32 x 01, salt 16 x 02, secret 8 x 03, ad 12 x 04
func test_argon2[] {
    mut pw: array[u8, 32];
    mut sa: array[u8, 16];
    mut se: array[u8, 8];
    mut ad: array[u8, 12];
    over[i = 0 until 32] { set pw[i] = 1; };
    over[i = 0 until 16] { set sa[i] = 2; };
    over[i = 0 until 8] { set se[i] = 3; };
    over[i = 0 until 12] { set ad[i] = 4; };
    mut o: array[u8, 32];
    expr a = heap::default_allocator[];
    match argon2::hash[argon2::Params[variant = argon2::Variant.D, t = 3, m = 32, lanes = 4], pw[..], sa[..], se[..], ad[..], o[..], a] {
        Ok[n] => { hx[o[..], "512b391b6f1162975371d30919734294f868e3be3984f3c1a13a4db9fabe4acb"]; },
        Err[e] => { fail["argon2d"]; },
    };
    match argon2::hash[argon2::Params[variant = argon2::Variant.I, t = 3, m = 32, lanes = 4], pw[..], sa[..], se[..], ad[..], o[..], a] {
        Ok[n] => { hx[o[..], "c814d9d1dc7f37aa13f0d77f2494bda1c8de6b016dd388d29952a4c4672b6ce8"]; },
        Err[e] => { fail["argon2i"]; },
    };
    match argon2::hash[argon2::Params[variant = argon2::Variant.Id, t = 3, m = 32, lanes = 4], pw[..], sa[..], se[..], ad[..], o[..], a] {
        Ok[n] => { hx[o[..], "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659"]; },
        Err[e] => { fail["argon2id"]; },
    };
}

func test_kmac[] {
    mut k: array[u8, 32];
    over[i = 0 until 32] {
        set k[i] = (0x40 + i) as u8;
    };
    mut d: array[u8, 64];
    kmac::kmac256[k[..], "\x00\x01\x02\x03" as slice[u8], "My Tagged Application" as slice[u8], d[..]];
    hx[d[..], "20c570c31346f703c9ac36c61c03cb64c3970d0cfc787e9b79599d273a68d2f7f69d4cc3de9d104a351689f27cf6f5951f0103f33f4f24871024d9c27773a8dd"];
}

func test_password[] {
    expr a = heap::default_allocator[];
    mut s: array[u8, 256];
    mut o = password::defaults[];
    set o.m = 64;
    set o.t = 1;
    match password::hash["hunter2" as slice[u8], o, s[..], a] {
        Ok[n] => {
            expr phc = s[0 until (n as u64)] as str;
            test::check[is_b[password::verify["hunter2" as slice[u8], phc, a], true], "right password"];
            test::check[is_b[password::verify["hunter3" as slice[u8], phc, a], false], "wrong password"];
            test::check[password::needs_rehash[phc, password::defaults[]], "weaker than defaults"];
            test::check[!password::needs_rehash[phc, o], "same options"];
        },
        Err[e] => { fail["password hash"]; },
    };
    // made by OpenSSL 3.5 (argon2id) and Python hashlib (scrypt, pbkdf2)
    test::check[is_b[password::verify["pw" as slice[u8], "$argon2id$v=19$m=65536,t=3,p=4$c29tZXNhbHQ$Gk4As49b9DavwMHIO2nML154gmDVnqFI", a], true], "openssl argon2id"];
    test::check[is_b[password::verify["pw" as slice[u8], "$scrypt$ln=10,r=8,p=1$c29tZXNhbHRzb21lc2FsdA$Dr4Mik05wWnkmtGjZyEA6Wc+NHtNHBhcGKn9AMaQOcg", a], true], "scrypt"];
    test::check[is_b[password::verify["pw" as slice[u8], "$pbkdf2-sha256$i=1000$c29tZXNhbHRzb21lc2FsdA$7Ntnu2xRXh88JtG/mxJzbcWk6jDSsdzM591I+LIDP9c", a], true], "pbkdf2"];
    match password::verify["pw" as slice[u8], "$argon2id$v=19$m=65536", a] {
        Ok[x] => { fail["malformed accepted"]; },
        Err[e] => {},
    };
}

func test_salt_key[] {
    mut s1: array[u8, 16];
    mut s2: array[u8, 16];
    test::check[is_ok[salt::generate[s1[..]]], "salt"];
    test::check[is_ok[salt::generate[s2[..]]], "salt 2"];
    mut same = true;
    over[i = 0 until 16] {
        if[s1[i] != s2[i]] { set same = false; };
    };
    test::check[!same, "salts differ"];
    mut tiny: array[u8, 4];
    test::check[!is_ok[salt::generate[tiny[..]]], "4-byte salt refused"];
    match key::generate[32] {
        Ok[k] => {
            match k.derive["a", 32] {
                Ok[ka] => {
                    match k.derive["b", 32] {
                        Ok[kb] => { test::check[!ka.equals[kb], "contexts separate keys"]; },
                        Err[e] => { fail["derive b"]; },
                    };
                },
                Err[e] => { fail["derive a"]; },
            };
            k.wipe[];
            test::eq[k.length[], 0];
        },
        Err[e] => { fail["key"]; },
    };
}
