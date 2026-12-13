// std::crypto hashes through std::test: FIPS / RFC vectors for MD5, SHA-1,
// SHA-2, SHA-3, SHAKE, BLAKE2, BLAKE3, and streaming across block edges.
// (Differential runs against Python hashlib/blake3 covered 16 lengths per
// algorithm when these were written.)
// flags: --test
// args: -q
// expect-out: test result: ok. 7 passed; 0 failed; 0 filtered out
use[std::crypto::hex];
use[std::crypto::md5];
use[std::crypto::sha1];
use[std::crypto::sha2];
use[std::crypto::sha3];
use[std::crypto::shake];
use[std::crypto::blake2];
use[std::crypto::blake3];
use[std::crypto::hash];

func hx[d: slice[u8], want: str] {
    mut s: array[u8, 300];
    match hex::encode[d, s[..]] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, want]; },
        Err[e] => { test::check[false, "hex encode"]; },
    };
}

expr ABC: str = "abc";
expr Q448: str = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";

func test_md5_sha1[] {
    mut d: array[u8, 20];
    md5::md5["" as slice[u8], d[..]];
    hx[d[0 until 16], "d41d8cd98f00b204e9800998ecf8427e"];
    md5::md5["The quick brown fox jumps over the lazy dog" as slice[u8], d[..]];
    hx[d[0 until 16], "9e107d9d372bb6826bd81d3542a419d6"];
    sha1::sha1[ABC as slice[u8], d[..]];
    hx[d[..], "a9993e364706816aba3e25717850c26c9cd0d89d"];
    sha1::sha1[Q448 as slice[u8], d[..]];
    hx[d[..], "84983e441c3bd26ebaae4aa1f95129e5e54670f1"];
}

func test_sha2[] {
    mut d: array[u8, 64];
    sha2::sha224[ABC as slice[u8], d[..]];
    hx[d[0 until 28], "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7"];
    sha2::sha256[ABC as slice[u8], d[..]];
    hx[d[0 until 32], "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"];
    sha2::sha256[Q448 as slice[u8], d[..]];
    hx[d[0 until 32], "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"];
    sha2::sha384[ABC as slice[u8], d[..]];
    hx[d[0 until 48], "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7"];
    sha2::sha512[ABC as slice[u8], d[..]];
    hx[d[..], "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"];
    sha2::sha512_256[ABC as slice[u8], d[..]];
    hx[d[0 until 32], "53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23"];
}

func test_sha3_shake[] {
    mut d: array[u8, 64];
    sha3::sha3_256["" as slice[u8], d[..]];
    hx[d[0 until 32], "a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a"];
    sha3::sha3_512[ABC as slice[u8], d[..]];
    hx[d[..], "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0"];
    shake::shake128["" as slice[u8], d[0 until 32]];
    hx[d[0 until 32], "7f9c2ba4e88f827d616045507605853ed73b8093f6efbc88eb1a6eacfa66ef26"];
    shake::shake256["" as slice[u8], d[0 until 32]];
    hx[d[0 until 32], "46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762f"];
}

func test_blake2[] {
    mut d: array[u8, 64];
    match blake2::blake2b[ABC as slice[u8], "" as slice[u8], d[..]] {
        Ok[n] => { hx[d[..], "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923"]; },
        Err[e] => { test::check[false, "blake2b"]; },
    };
    match blake2::blake2s[ABC as slice[u8], "" as slice[u8], d[0 until 32]] {
        Ok[n] => { hx[d[0 until 32], "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982"]; },
        Err[e] => { test::check[false, "blake2s"]; },
    };
    match blake2::blake2b_new[65, "" as slice[u8]] {
        Ok[h] => { test::check[false, "out_len 65 accepted"]; },
        Err[e] => {},
    };
}

// the official BLAKE3 vectors use input bytes i % 251
func test_blake3[] {
    mut m: array[u8, 1025];
    over[i = 0 until 1025] {
        set m[i] = (i % 251) as u8;
    };
    mut d: array[u8, 32];
    blake3::hash["" as slice[u8], d[..]];
    hx[d[..], "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"];
    blake3::hash[m[0 until 1], d[..]];
    hx[d[..], "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213"];
    blake3::hash[m[0 until 1024], d[..]];
    hx[d[..], "42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7"];
    blake3::hash[m[..], d[..]];
    hx[d[..], "d00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444"];
}

// feeding in uneven pieces gives the one-shot digest
func test_streaming[] {
    mut m: array[u8, 300];
    over[i = 0 until 300] {
        set m[i] = ((i * 7 + 3) & 255) as u8;
    };
    mut one: array[u8, 64];
    mut two: array[u8, 64];
    over[ai = 0 until 14] {
        expr a = hash::ALL[ai];
        expr hl = hash::digest_len[a] as u64;
        hash::digest[a, m[..], one[..]];
        mut h = hash::new[a];
        h.update[m[0 until 1]];
        h.update[m[1 until 64]];
        h.update[m[64 until 200]];
        h.update[m[200 until 300]];
        h.final[two[..]];
        test::check[sha2_eq[one[0 until hl], two[0 until hl]], hash::name[a]];
    };
    mut b = blake3::new[];
    b.update[m[0 until 100]];
    b.update[m[100 until 300]];
    b.finalize[one[0 until 32]];
    blake3::hash[m[..], two[0 until 32]];
    test::check[sha2_eq[one[0 until 32], two[0 until 32]], "blake3 streaming"];
}

func sha2_eq[a: slice[u8], b: slice[u8]] return[bool] {
    over[i = 0 until a.len] {
        if[a[i] != b[i]] {
            return false;
        };
    };
    return true;
}

func test_names[] {
    mut out: array[hash::Algorithm, 1];
    test::check[hash::from_name["sha3-256", out[..]], "sha3-256 known"];
    test::check[out[0] == hash::Algorithm.Sha3_256, "sha3-256 parsed"];
    test::check[!hash::from_name["sha4", out[..]], "sha4 unknown"];
    test::eq[hash::block_len[hash::Algorithm.Sha384], 128];
}
