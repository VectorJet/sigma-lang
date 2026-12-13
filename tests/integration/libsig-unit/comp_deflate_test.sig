// std::comp RFC 1951: stored, fixed-Huffman and dynamic-Huffman DEFLATE.
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::comp::deflate];
use[std::comp::error];

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] { return false; };
    };
    return true;
}

func test_fixed_block[] {
    mut packed: array[u8, 12] = [203, 72, 205, 201, 201, 87, 200, 32, 76, 42, 2, 0];
    mut out: array[u8, 64];
    match deflate::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 42];
            test::check[same[out[0 until (n as u64)], "hello hello hello hello hello hello hello!" as slice[u8]], "fixed Huffman output"];
        },
        Err[e] => { test::check[false, "fixed Huffman inflate"]; },
    };
}

func test_stored_block[] {
    mut packed: array[u8, 44] = [1, 39, 0, 216, 255,
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
        31, 32, 33, 34, 35, 36, 37, 38, 39];
    mut out: array[u8, 64];
    match deflate::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 39];
            over[i = 0 until 39] {
                test::eq[out[i] as i64, (i + 1) as i64];
            };
        },
        Err[e] => { test::check[false, "stored block inflate"]; },
    };
}

func test_dynamic_block[] {
    mut packed: array[u8, 60] = [11, 201, 72, 85, 40, 44, 205, 76, 206, 86, 72, 42,
        202, 47, 207, 83, 72, 203, 175, 80, 200, 42, 205, 45, 40, 86, 200, 47,
        75, 45, 82, 40, 1, 74, 231, 36, 86, 85, 42, 164, 228, 167, 235, 41, 132,
        140, 42, 30, 85, 60, 170, 120, 84, 177, 158, 130, 171, 159, 11, 0];
    mut out: array[u8, 1083];
    mut expected: array[u8, 1083];
    expr phrase: str = "The quick brown fox jumps over the lazy dog. ";
    over[i = 0 until 1080] {
        set expected[i] = phrase[i % 45];
    };
    set expected[1080] = 69;
    set expected[1081] = 78;
    set expected[1082] = 68;
    match deflate::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 1083];
            test::check[same[out[..], expected[..]], "dynamic Huffman output"];
        },
        Err[e] => { test::check[false, "dynamic Huffman inflate"]; },
    };
}

func test_empty_stream[] {
    mut packed: array[u8, 2] = [3, 0];
    mut out: array[u8, 1];
    match deflate::decompress[packed[..], out[..]] {
        Ok[n] => { test::eq[n, 0]; },
        Err[e] => { test::check[false, "empty stream inflate"]; },
    };
}

func test_bad_streams[] {
    mut bad_type: array[u8, 1] = [7];
    mut out: array[u8, 8];
    match deflate::decompress[bad_type[..], out[..]] {
        Ok[n] => { test::check[false, "reserved block type accepted"]; },
        Err[e] => { test::check[e == error::CompError.CorruptData, "reserved block type error"]; },
    };
    mut truncated: array[u8, 0];
    match deflate::decompress[truncated[..], out[..]] {
        Ok[n] => { test::check[false, "truncated stream accepted"]; },
        Err[e] => { test::check[e == error::CompError.Truncated, "truncated stream error"]; },
    };
    mut fixed: array[u8, 12] = [203, 72, 205, 201, 201, 87, 200, 32, 76, 42, 2, 0];
    mut tiny: array[u8, 4];
    match deflate::decompress[fixed[..], tiny[..]] {
        Ok[n] => { test::check[false, "small output buffer accepted"]; },
        Err[e] => { test::check[e == error::CompError.OutputTooSmall, "output buffer error"]; },
    };
}

func test_fixed_encoder[] {
    expr phrase: str = "the quick brown fox jumps over the lazy dog; ";
    mut source: array[u8, 2300];
    over[i = 0 until 2300] {
        set source[i] = phrase[i % (phrase.len as i64)];
    };
    mut packed: array[u8, 1024];
    mut decoded: array[u8, 2300];
    mut table: array[i64, 4096];
    match deflate::compress[source[..], packed[..], table[..]] {
        Ok[n] => {
            test::check[n < 1024, "fixed encoder emits bounded output"];
            match deflate::decompress[packed[0 until (n as u64)], decoded[..]] {
                Ok[m] => {
                    test::eq[m, 2300];
                    test::check[same[source[..], decoded[..]], "fixed encoder round trip"];
                },
                Err[e] => { test::check[false, "fixed encoder stream decode"]; },
            };
        },
        Err[e] => { test::check[false, "fixed encoder"]; },
    };
}
