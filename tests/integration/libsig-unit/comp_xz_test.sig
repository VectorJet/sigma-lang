// std::comp::xz and lzma: files xz made, round trips, and damaged input.
// flags: --test
// args: -q
// expect-out: test result: ok. 10 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::lzma];
use[std::comp::xz];

const PACKED: array[u8, 432] = [
    253, 55, 122, 88, 90, 0, 0, 4, 230, 214, 180, 70, 2, 0, 33, 1,
    22, 0, 0, 0, 116, 47, 229, 163, 224, 5, 219, 1, 110, 93, 0, 58,
    26, 8, 206, 118, 253, 172, 182, 47, 164, 174, 57, 253, 134, 29, 74, 227,
    212, 144, 163, 84, 161, 94, 148, 210, 101, 251, 116, 215, 224, 43, 42, 57,
    134, 104, 206, 92, 150, 17, 207, 102, 144, 130, 91, 71, 0, 108, 230, 60,
    121, 246, 181, 237, 90, 76, 179, 164, 201, 149, 73, 11, 88, 41, 160, 113,
    70, 119, 63, 185, 117, 150, 179, 151, 234, 68, 22, 85, 212, 221, 65, 14,
    91, 165, 220, 37, 56, 65, 161, 80, 88, 32, 118, 202, 118, 50, 164, 180,
    146, 166, 22, 235, 110, 106, 126, 3, 238, 161, 211, 123, 2, 98, 19, 72,
    94, 251, 40, 219, 8, 203, 65, 182, 159, 19, 238, 126, 232, 51, 176, 173,
    18, 169, 224, 46, 86, 78, 20, 88, 102, 69, 64, 34, 211, 213, 176, 99,
    108, 215, 121, 244, 76, 32, 164, 206, 112, 86, 163, 239, 198, 238, 243, 243,
    42, 238, 123, 80, 235, 104, 116, 175, 105, 72, 238, 232, 204, 236, 78, 6,
    206, 123, 101, 75, 244, 4, 100, 39, 143, 205, 213, 18, 143, 30, 35, 189,
    14, 142, 49, 215, 98, 54, 81, 118, 128, 219, 208, 41, 188, 104, 226, 143,
    173, 222, 149, 72, 97, 197, 217, 230, 74, 144, 143, 125, 225, 23, 36, 15,
    13, 147, 223, 233, 177, 87, 129, 24, 100, 232, 103, 22, 48, 226, 85, 215,
    20, 67, 13, 166, 34, 30, 50, 177, 103, 167, 222, 124, 33, 193, 239, 239,
    25, 153, 116, 240, 251, 4, 163, 30, 23, 84, 59, 64, 233, 246, 29, 48,
    49, 149, 61, 50, 9, 219, 30, 178, 230, 88, 28, 236, 39, 69, 70, 142,
    39, 176, 120, 7, 37, 3, 81, 199, 93, 175, 32, 26, 150, 117, 112, 58,
    40, 222, 17, 150, 25, 204, 105, 249, 122, 206, 5, 102, 247, 221, 233, 186,
    233, 46, 42, 83, 118, 127, 240, 156, 13, 253, 55, 98, 177, 125, 138, 56,
    133, 177, 61, 221, 189, 162, 58, 104, 87, 44, 230, 237, 22, 74, 205, 129,
    100, 197, 19, 223, 236, 94, 209, 220, 104, 155, 153, 227, 148, 0, 0, 0,
    58, 114, 182, 133, 167, 175, 177, 40, 0, 1, 138, 3, 220, 11, 0, 0,
    115, 112, 9, 91, 177, 196, 103, 251, 2, 0, 0, 0, 0, 4, 89, 90];

// words in an order anyone can repeat; the fixtures were made from the same
func fill[buf: mut slice[u8]] {
    expr words: array[str, 12] = ["the ", "of ", "and ", "compression ", "window ", "literal ", "match ", "distance ",
        "\n", "sigma ", "0x1f, ", "return "];
    mut x: i64  = 12345;
    mut at: i64 = 0;
    limit[at < (buf.len as i64)] {
        set x = (x * 1103515245 + 12345) & 0x7fffffff;
        expr w = words[(x >> 16) % 12];
        over[k = 0 until w.len] {
            if[at < (buf.len as i64)] { set buf[at] = w[k]; };
            set at += 1;
        };
    };
}

func noise[buf: mut slice[u8]] {
    mut x: u32 = 2463534242;
    over[k = 0 until buf.len] {
        set x = x ^^ (x << 13);
        set x = x ^^ (x >> 17);
        set x = x ^^ (x << 5);
        set buf[k] = (x & 255) as u8;
    };
}

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[k = 0 until a.len] { if[a[k] != b[k]] { return false; }; };
    return true;
}

func size_of[r: i64!error::CompError] return[i64] {
    return match r { Ok[n] => n, Err[e] => 0 - 1 };
}

func test_reference_file[] {
    mut want: array[u8, 1500];
    mut out: array[u8, 1600];
    fill[want[..]];
    expr n = size_of[xz::decompress[PACKED[..], out[..]]];
    test::eq[n, 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
}

func test_output_too_small[] {
    mut out: array[u8, 1500];
    test::eq[size_of[xz::decompress[PACKED[..], out[..]]], 1500];
    over[n = 0 until 1500] {
        match xz::decompress[PACKED[..], out[0 until n]] {
            Ok[k] => { test::check[false, "wrote past its output"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says that dst is too small"]; },
        };
    };
}

func test_truncated[] {
    mut out: array[u8, 1600];
    over[n = 0 until PACKED.len] {
        test::check[size_of[xz::decompress[PACKED[0 until n], out[..]]] != 1500, "half a file is not a file"];
    };
}

func test_damaged[] {
    mut out: array[u8, 1600];
    mut bad = PACKED;
    over[k = 0 until PACKED.len] {
        over[b = 0 until 8] {
            set bad[k] = PACKED[k] ^^ ((1 << b) as u8);
            expr n = size_of[xz::decompress[bad[..], out[..]]];
            test::check[n <= 1600, "stays inside its output"];
        };
        set bad[k] = PACKED[k];
    };
}

func round_trip[src: slice[u8], level: i64] {
    mut packed: array[u8, 90000];
    mut back: array[u8, 40000];
    mut work: array[u32, 49152];
    expr n = size_of[xz::compress[src, packed[..], work[..], level]];
    test::check[n >= 0 && n <= xz::max_compressed_len[src.len as i64], "fits the bound"];
    if[n < 0] { return; };
    test::eq[size_of[xz::decompress[packed[0 until n], back[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    // one byte less must be refused, not overrun
    test::eq[size_of[xz::compress[src, packed[0 until n - 1], work[..], level]], 0 - 1];
}

// how long it gets, once it has come back as it was
func packed_len[src: slice[u8], work: mut slice[u32], level: i64] return[i64] {
    mut packed: array[u8, 50000];
    mut back: array[u8, 40000];
    expr n = size_of[xz::compress[src, packed[..], work, level]];
    test::check[n >= 0, "fits"];
    if[n < 0] { return n; };
    test::eq[size_of[xz::decompress[packed[0 until n], back[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    return n;
}

// every level finds the matches there are, with all the work it asks for
func test_levels_with_all_work[] {
    mut data: array[u8, 40000];
    mut work: array[u32, 270000];
    test::check[xz::work_len[40000] <= 270000, "the test gives enough"];
    fill[data[..]];
    mut before: i64 = 40000;
    over[level = 1 until 10] {
        expr n = packed_len[data[..], work[..], level];
        test::check[n < 10000, "words pack to a quarter"];
        test::check[n <= before + before / 50, "a higher level is not worse"];
        set before = n;
    };
    over[n = 0 until 40] { expr small = packed_len[data[0 until n], work[..], 6]; };
}

func test_parser_on_noise_and_runs[] {
    mut data: array[u8, 40000];
    mut work: array[u32, 270000];
    noise[data[..]];
    over[k = 20000 until 30000] { set data[k] = data[k - 9000]; };
    over[k = 30000 until 40000] { set data[k] = 7; };
    test::check[packed_len[data[..], work[..], 4] < 21500, "only the noise is left"];
    test::check[packed_len[data[..], work[..], 9] < 21500, "only the noise is left"];
}

func test_round_trips[] {
    mut data: array[u8, 40000];

    fill[data[..]];
    round_trip[data[..], 1];
    round_trip[data[0 until 1], 1];
    round_trip[data[0 until 0], 1];
    noise[data[0 until 30000]];
    round_trip[data[..], 1];
    over[k = 0 until 40000] { set data[k] = 7; };
    round_trip[data[..], 1];

    fill[data[..]];
    round_trip[data[..], 5];
    round_trip[data[0 until 1], 5];
    round_trip[data[0 until 0], 5];
    noise[data[0 until 30000]];
    round_trip[data[..], 5];
    over[k = 0 until 40000] { set data[k] = 7; };
    round_trip[data[..], 5];

    fill[data[..]];
    round_trip[data[..], 9];
    round_trip[data[0 until 1], 9];
    round_trip[data[0 until 0], 9];
    noise[data[0 until 30000]];
    round_trip[data[..], 9];
    over[k = 0 until 40000] { set data[k] = 7; };
    round_trip[data[..], 9];

}

const TWO_STREAMS: array[u8, 168] = [
    253, 55, 122, 88, 90, 0, 0, 1, 105, 34, 222, 54, 2, 0, 33, 1,
    22, 0, 0, 0, 116, 47, 229, 163, 224, 0, 29, 0, 13, 93, 0, 52,
    25, 73, 238, 141, 233, 87, 58, 199, 216, 41, 64, 0, 0, 0, 0, 0,
    40, 251, 141, 202, 0, 1, 37, 30, 175, 88, 122, 50, 144, 66, 153, 13,
    1, 0, 0, 0, 0, 1, 89, 90, 0, 0, 0, 0, 0, 0, 0, 0,
    253, 55, 122, 88, 90, 0, 0, 10, 225, 251, 12, 161, 2, 0, 33, 1,
    22, 0, 0, 0, 116, 47, 229, 163, 1, 0, 4, 97, 103, 97, 105, 110,
    0, 0, 0, 0, 180, 201, 225, 64, 97, 194, 253, 69, 59, 54, 112, 14,
    59, 13, 160, 8, 219, 33, 137, 199, 17, 172, 98, 159, 15, 88, 48, 137,
    22, 78, 38, 125, 0, 1, 53, 5, 18, 131, 221, 242, 24, 155, 75, 154,
    1, 0, 0, 0, 0, 10, 89, 90];

const ALONE: array[u8, 385] = [
    93, 0, 0, 128, 0, 255, 255, 255, 255, 255, 255, 255, 255, 0, 58, 26,
    8, 206, 118, 253, 172, 182, 47, 164, 174, 57, 253, 134, 29, 74, 227, 212,
    144, 163, 84, 161, 94, 148, 210, 101, 251, 116, 215, 224, 43, 42, 57, 134,
    104, 206, 92, 150, 17, 207, 102, 144, 130, 91, 71, 0, 108, 230, 60, 121,
    246, 181, 237, 90, 76, 179, 164, 201, 149, 73, 11, 88, 41, 160, 113, 70,
    119, 63, 185, 117, 150, 179, 151, 234, 68, 22, 85, 212, 221, 65, 14, 91,
    165, 220, 37, 56, 65, 161, 80, 88, 32, 118, 202, 118, 50, 164, 180, 146,
    166, 22, 235, 110, 106, 126, 3, 238, 161, 211, 123, 2, 98, 19, 72, 94,
    251, 40, 219, 8, 203, 65, 182, 159, 19, 238, 126, 232, 51, 176, 173, 18,
    169, 224, 46, 86, 78, 20, 88, 102, 69, 64, 34, 211, 213, 176, 99, 108,
    215, 121, 244, 76, 32, 164, 206, 112, 86, 163, 239, 198, 238, 243, 243, 42,
    238, 123, 80, 235, 104, 116, 175, 105, 72, 238, 232, 204, 236, 78, 6, 206,
    123, 101, 75, 244, 4, 100, 39, 143, 205, 213, 18, 143, 30, 35, 189, 14,
    142, 49, 215, 98, 54, 81, 118, 128, 219, 208, 41, 188, 104, 226, 143, 173,
    222, 149, 72, 97, 197, 217, 230, 74, 144, 143, 125, 225, 23, 36, 15, 13,
    147, 223, 233, 177, 87, 129, 24, 100, 232, 103, 22, 48, 226, 85, 215, 20,
    67, 13, 166, 34, 30, 50, 177, 103, 167, 222, 124, 33, 193, 239, 239, 25,
    153, 116, 240, 251, 4, 163, 30, 23, 84, 59, 64, 233, 246, 29, 48, 49,
    149, 61, 50, 9, 219, 30, 178, 230, 88, 28, 236, 39, 69, 70, 142, 39,
    176, 120, 7, 37, 3, 81, 199, 93, 175, 32, 26, 150, 117, 112, 58, 40,
    222, 17, 150, 25, 204, 105, 249, 122, 206, 5, 102, 247, 221, 233, 186, 233,
    46, 42, 83, 118, 127, 240, 156, 13, 253, 55, 98, 177, 125, 138, 56, 133,
    177, 61, 221, 189, 162, 58, 104, 87, 44, 230, 237, 22, 74, 205, 129, 100,
    197, 19, 223, 236, 94, 209, 220, 104, 162, 191, 254, 225, 254, 243, 20, 159,
    238];

func test_several_streams[] {
    mut out: array[u8, 64];
    test::eq[size_of[xz::decompress[TWO_STREAMS[..], out[..]]], 35];
    test::eq_str[out[0 until 35] as str, "hello hello hello hello hello!again"];
}

func test_lzma_file[] {
    mut want: array[u8, 1500];
    mut out: array[u8, 1600];
    mut work: array[u32, 16384];
    mut packed: array[u8, 1800];
    fill[want[..]];
    test::eq[size_of[lzma::decompress[ALONE[..], out[..]]], 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
    expr n = size_of[lzma::compress[want[..], packed[..], work[..], 6]];
    test::check[n > 0 && n < 700, "packs as well as lzma does"];
    test::eq[size_of[lzma::decompress[packed[0 until n], out[..]]], 1500];
    test::check[same[out[0 until 1500], want[..]], "comes back as it was"];
}

// Where nothing matches for long the search strides ahead, and must still
// stop where the data does.
func test_noise_to_the_end[] {
    mut data: array[u8, 40000];
    noise[data[..]];
    over[k = 0 until 6] {
        round_trip[data[0 until 40000 - k * 37], 5];
        round_trip[data[0 until 40000 - k * 37], 9];
    };
}
