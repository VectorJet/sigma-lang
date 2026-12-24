// std::comp::snappy: files the reference encoder made, round trips, and damaged input.
// flags: --test
// args: -q
// expect-out: test result: ok. 7 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::snappy];

const PACKED: array[u8, 560] = [
    220, 11, 108, 116, 104, 101, 32, 119, 105, 110, 100, 111, 119, 32, 111, 102,
    32, 109, 97, 116, 99, 104, 32, 100, 105, 115, 116, 97, 110, 99, 101, 1,
    18, 68, 111, 102, 32, 97, 110, 100, 32, 48, 120, 49, 102, 44, 32, 115,
    105, 103, 109, 97, 17, 47, 21, 38, 1, 32, 40, 99, 111, 109, 112, 114,
    101, 115, 115, 105, 111, 110, 50, 12, 0, 25, 91, 0, 10, 9, 61, 8,
    116, 104, 101, 25, 58, 68, 111, 102, 32, 114, 101, 116, 117, 114, 110, 32,
    10, 108, 105, 116, 101, 114, 97, 108, 17, 49, 13, 56, 13, 7, 9, 59,
    9, 132, 13, 49, 0, 109, 5, 170, 13, 32, 50, 20, 0, 9, 39, 46,
    145, 0, 21, 170, 9, 27, 21, 15, 13, 147, 9, 94, 1, 198, 9, 10,
    0, 10, 21, 33, 13, 95, 8, 111, 102, 32, 17, 159, 50, 51, 0, 25,
    191, 1, 61, 9, 93, 9, 6, 1, 16, 21, 70, 4, 116, 104, 37, 74,
    9, 93, 4, 111, 102, 54, 25, 0, 13, 99, 9, 55, 4, 111, 102, 17,
    16, 0, 10, 50, 211, 0, 0, 109, 5, 237, 9, 36, 13, 25, 21, 94,
    1, 107, 9, 91, 0, 116, 57, 203, 17, 175, 4, 111, 102, 13, 54, 17,
    17, 21, 55, 0, 10, 1, 56, 13, 76, 4, 10, 10, 1, 59, 46, 50,
    1, 0, 109, 5, 113, 1, 35, 17, 57, 13, 168, 45, 0, 1, 26, 13,
    18, 77, 33, 9, 50, 57, 59, 70, 78, 0, 13, 48, 9, 41, 9, 6,
    17, 93, 9, 192, 46, 51, 0, 46, 12, 0, 13, 166, 17, 45, 9, 59,
    41, 13, 1, 136, 0, 10, 9, 11, 9, 6, 13, 44, 8, 116, 104, 101,
    17, 24, 1, 35, 21, 246, 9, 37, 21, 15, 1, 28, 12, 10, 10, 111,
    102, 5, 48, 21, 22, 13, 169, 13, 75, 1, 36, 13, 18, 1, 11, 1,
    4, 5, 94, 21, 47, 13, 40, 13, 36, 46, 185, 0, 0, 109, 37, 70,
    37, 93, 9, 11, 118, 232, 0, 9, 30, 13, 72, 0, 10, 46, 73, 0,
    13, 20, 1, 124, 21, 119, 9, 82, 49, 21, 8, 116, 104, 101, 13, 64,
    4, 111, 102, 1, 3, 9, 233, 13, 155, 46, 116, 2, 9, 25, 17, 55,
    58, 78, 0, 0, 109, 5, 177, 9, 136, 8, 116, 104, 101, 13, 16, 13,
    126, 13, 77, 9, 30, 13, 20, 81, 167, 1, 154, 17, 84, 17, 8, 77,
    25, 62, 218, 3, 0, 109, 5, 100, 69, 127, 45, 121, 0, 116, 105, 32,
    46, 241, 0, 13, 60, 1, 26, 1, 91, 46, 27, 0, 9, 128, 21, 185,
    1, 35, 17, 114, 0, 109, 9, 91, 70, 46, 0, 9, 245, 21, 52, 0,
    10, 9, 41, 0, 116, 65, 37, 1, 5, 9, 31, 0, 109, 5, 62, 46,
    61, 0, 13, 242, 9, 31, 21, 62, 9, 129, 1, 151, 13, 32, 21, 26,
    13, 16, 9, 73, 50, 135, 0, 21, 35, 9, 76, 45, 62, 21, 22, 13,
    57, 54, 200, 0, 21, 30, 17, 23, 13, 38, 9, 128, 8, 116, 104, 101,
    50, 172, 0, 1, 16, 17, 41, 28, 48, 120, 49, 102, 44, 32, 114, 101];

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
    expr n = size_of[snappy::decompress[PACKED[..], out[..]]];
    test::eq[n, 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
}

func test_output_too_small[] {
    mut out: array[u8, 1500];
    test::eq[size_of[snappy::decompress[PACKED[..], out[..]]], 1500];
    over[n = 0 until 1500] {
        match snappy::decompress[PACKED[..], out[0 until n]] {
            Ok[k] => { test::check[false, "wrote past its output"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says that dst is too small"]; },
        };
    };
}

func test_truncated[] {
    mut out: array[u8, 1600];
    over[n = 0 until PACKED.len] {
        test::check[size_of[snappy::decompress[PACKED[0 until n], out[..]]] != 1500, "half a file is not a file"];
    };
}

func test_damaged[] {
    mut out: array[u8, 1600];
    mut bad = PACKED;
    over[k = 0 until PACKED.len] {
        over[b = 0 until 8] {
            set bad[k] = PACKED[k] ^^ ((1 << b) as u8);
            expr n = size_of[snappy::decompress[bad[..], out[..]]];
            test::check[n <= 1600, "stays inside its output"];
        };
        set bad[k] = PACKED[k];
    };
}

func round_trip[src: slice[u8], level: i64] {
    mut packed: array[u8, 90000];
    mut back: array[u8, 40000];
    mut work: array[u32, 4096];
    expr n = size_of[snappy::compress[src, packed[..], work[..]]];
    test::check[n >= 0 && n <= snappy::max_compressed_len[src.len as i64], "fits the bound"];
    if[n < 0] { return; };
    test::eq[size_of[snappy::decompress[packed[0 until n], back[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    // one byte less must be refused, not overrun
    test::eq[size_of[snappy::compress[src, packed[0 until n - 1], work[..]]], 0 - 1];
}

func test_round_trips[] {
    mut data: array[u8, 40000];

    fill[data[..]];
    round_trip[data[..], 0];
    round_trip[data[0 until 1], 0];
    round_trip[data[0 until 0], 0];
    noise[data[0 until 30000]];
    round_trip[data[..], 0];
    over[k = 0 until 40000] { set data[k] = 7; };
    round_trip[data[..], 0];

}

const FRAMED: array[u8, 578] = [
    255, 6, 0, 0, 115, 78, 97, 80, 112, 89, 0, 52, 2, 0, 8, 211,
    68, 249, 220, 11, 108, 116, 104, 101, 32, 119, 105, 110, 100, 111, 119, 32,
    111, 102, 32, 109, 97, 116, 99, 104, 32, 100, 105, 115, 116, 97, 110, 99,
    101, 1, 18, 68, 111, 102, 32, 97, 110, 100, 32, 48, 120, 49, 102, 44,
    32, 115, 105, 103, 109, 97, 17, 47, 21, 38, 1, 32, 40, 99, 111, 109,
    112, 114, 101, 115, 115, 105, 111, 110, 50, 12, 0, 25, 91, 0, 10, 9,
    61, 8, 116, 104, 101, 25, 58, 68, 111, 102, 32, 114, 101, 116, 117, 114,
    110, 32, 10, 108, 105, 116, 101, 114, 97, 108, 17, 49, 13, 56, 13, 7,
    9, 59, 9, 132, 13, 49, 0, 109, 5, 170, 13, 32, 50, 20, 0, 9,
    39, 46, 145, 0, 21, 170, 9, 27, 21, 15, 13, 147, 9, 94, 1, 198,
    9, 10, 0, 10, 21, 33, 13, 95, 8, 111, 102, 32, 17, 159, 50, 51,
    0, 25, 191, 1, 61, 9, 93, 9, 6, 1, 16, 21, 70, 4, 116, 104,
    37, 74, 9, 93, 4, 111, 102, 54, 25, 0, 13, 99, 9, 55, 4, 111,
    102, 17, 16, 0, 10, 50, 211, 0, 0, 109, 5, 237, 9, 36, 13, 25,
    21, 94, 1, 107, 9, 91, 0, 116, 57, 203, 17, 175, 4, 111, 102, 13,
    54, 17, 17, 21, 55, 0, 10, 1, 56, 13, 76, 4, 10, 10, 1, 59,
    46, 50, 1, 0, 109, 5, 113, 1, 35, 17, 57, 13, 168, 45, 0, 1,
    26, 13, 18, 77, 33, 9, 50, 57, 59, 70, 78, 0, 13, 48, 9, 41,
    9, 6, 17, 93, 9, 192, 46, 51, 0, 46, 12, 0, 13, 166, 17, 45,
    9, 59, 41, 13, 1, 136, 0, 10, 9, 11, 9, 6, 13, 44, 8, 116,
    104, 101, 17, 24, 1, 35, 21, 246, 9, 37, 21, 15, 1, 28, 12, 10,
    10, 111, 102, 5, 48, 21, 22, 13, 169, 13, 75, 1, 36, 13, 18, 1,
    11, 1, 4, 5, 94, 21, 47, 13, 40, 13, 36, 46, 185, 0, 0, 109,
    37, 70, 37, 93, 9, 11, 118, 232, 0, 9, 30, 13, 72, 0, 10, 46,
    73, 0, 13, 20, 1, 124, 21, 119, 9, 82, 49, 21, 8, 116, 104, 101,
    13, 64, 4, 111, 102, 1, 3, 9, 233, 13, 155, 46, 116, 2, 9, 25,
    17, 55, 58, 78, 0, 0, 109, 5, 177, 9, 136, 8, 116, 104, 101, 13,
    16, 13, 126, 13, 77, 9, 30, 13, 20, 81, 167, 1, 154, 17, 84, 17,
    8, 77, 25, 62, 218, 3, 0, 109, 5, 100, 69, 127, 45, 121, 0, 116,
    105, 32, 46, 241, 0, 13, 60, 1, 26, 1, 91, 46, 27, 0, 9, 128,
    21, 185, 1, 35, 17, 114, 0, 109, 9, 91, 70, 46, 0, 9, 245, 21,
    52, 0, 10, 9, 41, 0, 116, 65, 37, 1, 5, 9, 31, 0, 109, 5,
    62, 46, 61, 0, 13, 242, 9, 31, 21, 62, 9, 129, 1, 151, 13, 32,
    21, 26, 13, 16, 9, 73, 50, 135, 0, 21, 35, 9, 76, 45, 62, 21,
    22, 13, 57, 54, 200, 0, 21, 30, 17, 23, 13, 38, 9, 128, 8, 116,
    104, 101, 50, 172, 0, 1, 16, 17, 41, 28, 48, 120, 49, 102, 44, 32,
    114, 101];

func test_framed[] {
    mut want: array[u8, 1500];
    mut out: array[u8, 1600];
    mut packed: array[u8, 1800];
    mut work: array[u32, 256];
    fill[want[..]];
    test::eq[size_of[snappy::decompress_frame[FRAMED[..], out[..]]], 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
    expr n = size_of[snappy::compress_frame[want[..], packed[..], work[..]]];
    test::check[n > 0 && n < 1500, "packs"];
    test::eq[size_of[snappy::decompress_frame[packed[0 until n], out[..]]], 1500];
    test::check[same[out[0 until 1500], want[..]], "comes back as it was"];
}

// Copies from before the output, while there is little of it, in a block long
// enough for the fast loop and right in every other way.
func test_copy_from_before_the_output[] {
    mut packed: array[u8, 1100];
    mut out: array[u8, 1200];
    over[lit = 1 until 24] {
        over[past = 0 until 40] {
            expr distance  = lit + past;
            expr want      = lit + 10 + 16 * 60;
            set packed[0]  = ((want & 127) | 128) as u8;
            set packed[1]  = (want >> 7) as u8;
            set packed[2]  = ((lit - 1) << 2) as u8;
            mut n: i64     = 3;
            over[k = 0 until lit] {
                set packed[n] = 97;
                set n += 1;
            };
            set packed[n]     = (2 | (9 << 2)) as u8;
            set packed[n + 1] = distance as u8;
            set packed[n + 2] = 0;
            set n += 3;
            over[k = 0 until 16] {
                set packed[n] = (59 << 2) as u8;
                over[j = 1 until 61] { set packed[n + j] = 98; };
                set n += 61;
            };
            expr got = size_of[snappy::decompress[packed[0 until n], out[..]]];
            if[past == 0] { test::eq[got, want]; } else { test::check[got < 0, "refused"]; };
        };
    };
}
