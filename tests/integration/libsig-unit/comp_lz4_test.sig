// std::comp LZ4 raw-block and independent-block frame round trips.
// flags: --test
// args: -q
// expect-out: test result: ok. 7 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::lz4];

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] {
            return false;
        };
    };
    return true;
}

func test_literal_block[] {
    mut packed: array[u8, 6] = [80, 104, 101, 108, 108, 111];
    mut out: array[u8, 16];
    match lz4::decompress_block[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 5];
            test::eq_str[out[0 until 5] as str, "hello"];
        },
        Err[e] => { test::check[false, "literal block decode"]; },
    };
}

// A raw block emitted by liblz4's LZ4_compress_default for this input.
func test_reference_block[] {
    expr source: str = "abcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdexyzabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcdeabcde";
    mut packed: array[u8, 25] = [95, 97, 98, 99, 100, 101, 5, 0, 26, 63, 120, 121, 122, 48, 0, 26, 6, 45, 0, 80, 97, 98, 99, 100, 101];
    mut out: array[u8, 128];
    match lz4::decompress_block[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 113];
            test::check[same[out[0 until (n as u64)], source as slice[u8]], "liblz4 reference block"];
        },
        Err[e] => { test::check[false, "liblz4 reference block decode"]; },
    };
}

func test_block_roundtrip[] {
    mut src: array[u8, 4096];
    over[i = 0 until 4096] {
        // Mix a short period with a longer changing tail to exercise matches
        // and literal sequences in the same block.
        mut value: i64 = 0;
        if[i % 97 < 80] {
            set value = (i % 13) + 65;
        } else {
            set value = (i * 29 + 7) & 255;
        };
        set src[i] = value as u8;
    };
    mut packed: array[u8, 4200];
    mut back: array[u8, 4096];
    mut table: array[i64, 4096];
    match lz4::compress_block[src[..], packed[..], table[..]] {
        Ok[m] => {
            test::check[m < 4096, "compresses repetitive block"];
            match lz4::decompress_block[packed[0 until (m as u64)], back[..]] {
                Ok[n] => {
                    test::eq[n, 4096];
                    test::check[same[src[..], back[..]], "block round trip"];
                },
                Err[e] => { test::check[false, "block decode"]; },
            };
        },
        Err[e] => { test::check[false, "block encode"]; },
    };
}

func test_block_errors[] {
    mut bad: array[u8, 3] = [0, 0, 0];
    mut out: array[u8, 8];
    match lz4::decompress_block[bad[..], out[..]] {
        Ok[n] => { test::check[false, "zero offset accepted"]; },
        Err[e] => { test::check[e == error::CompError.CorruptData, "zero offset error"]; },
    };
    mut no_tail: array[u8, 4] = [16, 65, 1, 0];
    match lz4::decompress_block[no_tail[..], out[..]] {
        Ok[n] => { test::check[false, "block ending in a match accepted"]; },
        Err[e] => { test::check[e == error::CompError.CorruptData, "missing final literals error"]; },
    };
    mut short: array[u8, 1] = [240];
    match lz4::decompress_block[short[..], out[..]] {
        Ok[n] => { test::check[false, "truncated literal length accepted"]; },
        Err[e] => { test::check[e == error::CompError.Truncated, "truncated length error"]; },
    };
    mut tiny: array[i64, 4];
    mut input: array[u8, 16];
    match lz4::compress_block[input[..], out[..], tiny[..]] {
        Ok[n] => { test::check[false, "short hash table accepted"]; },
        Err[e] => { test::check[e == error::CompError.ScratchTooSmall, "scratch error"]; },
    };
}

func test_frame_roundtrip[] {
    mut src: array[u8, 8192];
    over[i = 0 until 8192] {
        set src[i] = ((i % 31) * 3 + 64) as u8;
    };
    mut frame: array[u8, 8300];
    mut back: array[u8, 8192];
    mut table: array[i64, 4096];
    match lz4::compress_frame[src[..], frame[..], table[..]] {
        Ok[m] => {
            match lz4::decompress_frame[frame[0 until (m as u64)], back[..]] {
                Ok[n] => {
                    test::eq[n, 8192];
                    test::check[same[src[..], back[..]], "frame round trip"];
                },
                Err[e] => { test::check[false, "frame decode"]; },
            };
            set frame[m - 1] = frame[m - 1] ^^ 1;
            match lz4::decompress_frame[frame[0 until (m as u64)], back[..]] {
                Ok[n] => { test::check[false, "bad frame checksum accepted"]; },
                Err[e] => { test::check[e == error::CompError.BadChecksum, "frame checksum error"]; },
            };
            set frame[m - 1] = frame[m - 1] ^^ 1;
            set frame[14] = frame[14] ^^ 1;
            match lz4::decompress_frame[frame[0 until (m as u64)], back[..]] {
                Ok[n] => { test::check[false, "bad header checksum accepted"]; },
                Err[e] => { test::check[e == error::CompError.BadChecksum, "frame header checksum error"]; },
            };
        },
        Err[e] => { test::check[false, "frame encode"]; },
    };
}

func test_empty_frame[] {
    mut frame: array[u8, 23];
    mut back: array[u8, 1];
    mut table: array[i64, 4096];
    match lz4::compress_frame["" as slice[u8], frame[..], table[..]] {
        Ok[m] => {
            test::eq[m, 23];
            match lz4::decompress_frame[frame[..], back[..]] {
                Ok[n] => { test::eq[n, 0]; },
                Err[e] => { test::check[false, "empty frame decode"]; },
            };
        },
        Err[e] => { test::check[false, "empty frame encode"]; },
    };
}

// Two raw independent blocks in one frame, assembled against the LZ4 frame
// descriptor and XXH32 checksums. The decoder must continue past block one.
func test_multi_block_frame[] {
    mut frame: array[u8, 41] = [4, 34, 77, 24, 108, 64, 10, 0, 0, 0, 0, 0, 0, 0, 250,
        5, 0, 0, 128, 104, 101, 108, 108, 111,
        5, 0, 0, 128, 119, 111, 114, 108, 100,
        0, 0, 0, 0, 2, 226, 98, 35];
    mut out: array[u8, 10];
    match lz4::decompress_frame[frame[..], out[..]] {
        Ok[n] => {
            test::eq[n, 10];
            test::eq_str[out[..] as str, "helloworld"];
        },
        Err[e] => { test::check[false, "multi-block frame decode"]; },
    };
}
