// std::crypto ciphers and AEADs through std::test: FIPS 197 AES, NIST GCM
// test cases 4 and 16, RFC 8439 ChaCha20 / Poly1305 / ChaCha20-Poly1305,
// XChaCha20-Poly1305, tamper rejection, nonce sequences.
// flags: --test
// args: -q
// expect-out: test result: ok. 7 passed; 0 failed; 0 filtered out
use[std::crypto::hex];
use[std::crypto::aes];
use[std::crypto::gcm];
use[std::crypto::chacha20];
use[std::crypto::poly1305];
use[std::crypto::aead];
use[std::crypto::nonce];
use[std::crypto::error];

func hx[d: slice[u8], want: str] {
    mut s: array[u8, 400];
    match hex::encode[d, s[..]] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, want]; },
        Err[e] => { test::check[false, "hex encode"]; },
    };
}

// hex text into b; its length (0 on bad input)
func unhex[s: str, b: mut slice[u8]] return[u64] {
    return match hex::decode[s, b] {
        Ok[n] => n as u64,
        Err[e] => 0,
    };
}

func fail[what: str] {
    test::check[false, what];
}

expr KEY256: str = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";

func test_aes_blocks[] {
    mut k: array[u8, 32];
    mut pt: array[u8, 16];
    mut ct: array[u8, 16];
    mut back: array[u8, 16];
    unhex[KEY256, k[..]];
    unhex["00112233445566778899aabbccddeeff", pt[..]];
    expr want: array[str, 3] = ["69c4e0d86a7b0430d8cdb78070b4c55a", "dda97ca4864cdfe06eaf70a0ec0d7191", "8ea2b7ca516745bfeafc49904b496089"];
    over[i = 0 until 3] {
        match aes::new[k[0 until ((16 + i * 8) as u64)]] {
            Ok[c] => {
                c.encrypt[pt[..], ct[..]];
                hx[ct[..], want[i]];
                c.decrypt[ct[..], back[..]];
                hx[back[..], "00112233445566778899aabbccddeeff"];
            },
            Err[e] => { fail["aes key"]; },
        };
    };
    match aes::new[k[0 until 20]] {
        Ok[c] => { fail["20-byte key accepted"]; },
        Err[e] => {},
    };
}

func test_gcm[] {
    mut k: array[u8, 32];
    mut iv: array[u8, 12];
    mut pt: array[u8, 60];
    mut ad: array[u8, 20];
    mut out: array[u8, 76];
    mut back: array[u8, 60];
    unhex["feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308", k[..]];
    unhex["cafebabefacedbaddecaf888", iv[..]];
    unhex["d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39", pt[..]];
    unhex["feedfacedeadbeeffeedfacedeadbeefabaddad2", ad[..]];
    match gcm::new[k[0 until 16]] {
        Ok[g] => {
            match g.seal[iv[..], ad[..], pt[..], out[..]] {
                Ok[n] => { hx[out[..], "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e0915bc94fbc3221a5db94fae95ae7121a47"]; },
                Err[e] => { fail["gcm seal"]; },
            };
        },
        Err[e] => { fail["gcm key"]; },
    };
    match aead::seal_with[aead::Algorithm.Aes256Gcm, k[..], iv[..], ad[..], pt[..], out[..]] {
        Ok[n] => { hx[out[60 until 76], "76fc6ece0f4e1768cddf8853bb2d551b"]; },
        Err[e] => { fail["aes-256-gcm seal"]; },
    };
    match aead::open_with[aead::Algorithm.Aes256Gcm, k[..], iv[..], ad[..], out[..], back[..]] {
        Ok[n] => { hx[back[..], "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39"]; },
        Err[e] => { fail["aes-256-gcm open"]; },
    };
    set ad[0] = ad[0] ^^ 1;
    match aead::open_with[aead::Algorithm.Aes256Gcm, k[..], iv[..], ad[..], out[..], back[..]] {
        Ok[n] => { fail["changed aad accepted"]; },
        Err[e] => { test::check[e == error::CryptoError.AuthenticationFailed, "auth error"]; },
    };
}

func test_chacha_poly[] {
    mut k: array[u8, 32];
    mut n: array[u8, 12];
    mut ks: array[u8, 64];
    unhex[KEY256, k[..]];
    unhex["000000090000004a00000000", n[..]];
    chacha20::block[k[..], 1, n[..], ks[..]];
    hx[ks[..], "10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4ed2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e"];
    mut pk: array[u8, 32];
    unhex["85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b", pk[..]];
    mut tag: array[u8, 16];
    poly1305::mac[pk[..], "Cryptographic Forum Research Group" as slice[u8], tag[..]];
    hx[tag[..], "a8061dc1305136c6c22b8baf0c0127a9"];
}

expr SUNSCREEN: str = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";

func test_chacha20poly1305[] {
    mut k: array[u8, 32];
    mut n: array[u8, 12];
    mut ad: array[u8, 12];
    unhex["808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f", k[..]];
    unhex["070000004041424344454647", n[..]];
    unhex["50515253c0c1c2c3c4c5c6c7", ad[..]];
    mut out: array[u8, 130];
    mut back: array[u8, 114];
    match aead::seal[k[..], n[..], ad[..], SUNSCREEN as slice[u8], out[..]] {
        Ok[m] => {
            test::eq[m, 130];
            hx[out[114 until 130], "1ae10b594f09e26a7e902ecbd0600691"];
            hx[out[0 until 16], "d31a8d34648e60db7b86afbc53ef7ec2"];
        },
        Err[e] => { fail["seal"]; },
    };
    match aead::open[k[..], n[..], ad[..], out[..], back[..]] {
        Ok[m] => { test::eq_str[back[..] as str, SUNSCREEN]; },
        Err[e] => { fail["open"]; },
    };
    set out[40] = out[40] ^^ 128;
    match aead::open[k[..], n[..], ad[..], out[..], back[..]] {
        Ok[m] => { fail["tampered ciphertext accepted"]; },
        Err[e] => {},
    };
}

func test_xchacha[] {
    mut k: array[u8, 32];
    mut n: array[u8, 24];
    mut ad: array[u8, 12];
    unhex["808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f", k[..]];
    unhex["404142434445464748494a4b4c4d4e4f5051525354555657", n[..]];
    unhex["50515253c0c1c2c3c4c5c6c7", ad[..]];
    mut out: array[u8, 130];
    match aead::seal_with[aead::Algorithm.XChaCha20Poly1305, k[..], n[..], ad[..], SUNSCREEN as slice[u8], out[..]] {
        Ok[m] => {
            hx[out[0 until 16], "bd6d179d3e83d43b9576579493c0e939"];
            hx[out[114 until 130], "c0875924c1c7987947deafd8780acf49"];
        },
        Err[e] => { fail["xseal"]; },
    };
    match aead::seal_with[aead::Algorithm.XChaCha20Poly1305, k[..], n[0 until 12], ad[..], SUNSCREEN as slice[u8], out[..]] {
        Ok[m] => { fail["12-byte nonce for XChaCha accepted"]; },
        Err[e] => {},
    };
}

func test_nonces[] {
    mut p: array[u8, 4];
    set p[3] = 7;
    mut n: array[u8, 12];
    match nonce::counter_new[p[..]] {
        Ok[c] => {
            match c.next[n[..]] { Ok[x] => {}, Err[e] => { fail["next"]; }, };
            match c.next[n[..]] { Ok[x] => {}, Err[e] => { fail["next 2"]; }, };
            hx[n[..], "000000070000000000000001"];
        },
        Err[e] => { fail["counter"]; },
    };
    mut iv: array[u8, 12];
    over[i = 0 until 12] {
        set iv[i] = 255;
    };
    nonce::xor_seq[iv[..], 258, n[..]];
    hx[n[..], "fffffffffffffffffffffefd"];
}

// apply runs four blocks at a time on simd lanes from 256 bytes up: it
// must equal block-by-block keystream at every length and counter offset
func test_chacha_long[] {
    mut key: array[u8, 32];
    mut non: array[u8, 12];
    over[i = 0 until 32] {
        set key[i] = (i * 7 + 1) as u8;
    };
    over[i = 0 until 12] {
        set non[i] = (i * 3) as u8;
    };
    mut src: array[u8, 1100];
    over[i = 0 until 1100] {
        set src[i] = ((i * 13) & 255) as u8;
    };
    mut got: array[u8, 1100];
    mut ks: array[u8, 64];
    mut bad: i64 = 0;
    expr lens: array[u64, 7] = [255, 256, 257, 511, 512, 1000, 1100];
    over[li = 0 until 7] {
        expr n = lens[li];
        match chacha20::apply[key[..], non[..], 4294967270, src[0 until n], got[0 until n]] {
            Ok[m] => {},
            Err[e] => { fail["apply"]; },
        };
        over[i = 0 until n] {
            if[i % 64 == 0] {
                chacha20::block[key[..], (4294967270 as u32) +% ((i / 64) as u32), non[..], ks[..]];
            };
            if[got[i] != (src[i] ^^ ks[i % 64])] {
                set bad += 1;
            };
        };
    };
    test::eq[bad, 0];
}
