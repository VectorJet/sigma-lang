// std::comp::zstd: files the reference encoder made, round trips, and damaged input.
// flags: --test
// args: -q
// expect-out: test result: ok. 11 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::zstd];

const PACKED: array[u8, 355] = [
    40, 181, 47, 253, 100, 220, 4, 173, 10, 0, 162, 5, 17, 17, 160, 237,
    240, 177, 168, 152, 253, 155, 212, 82, 85, 1, 10, 236, 7, 109, 66, 231,
    62, 247, 255, 159, 251, 220, 71, 202, 214, 29, 244, 84, 236, 185, 101, 87,
    125, 90, 91, 182, 82, 15, 77, 229, 180, 4, 44, 98, 72, 162, 148, 59,
    119, 40, 117, 237, 144, 52, 195, 105, 74, 238, 132, 77, 212, 129, 185, 198,
    5, 128, 145, 168, 129, 151, 212, 99, 218, 13, 16, 18, 131, 32, 58, 59,
    17, 160, 4, 20, 54, 196, 10, 36, 5, 21, 24, 86, 50, 108, 6, 0,
    168, 23, 238, 181, 27, 66, 16, 229, 67, 180, 4, 56, 235, 16, 22, 140,
    84, 156, 26, 248, 129, 11, 214, 130, 112, 62, 53, 164, 69, 0, 21, 62,
    50, 213, 254, 245, 137, 77, 7, 233, 104, 136, 20, 220, 92, 147, 63, 56,
    136, 145, 29, 62, 204, 41, 134, 187, 123, 202, 129, 104, 118, 11, 30, 55,
    169, 35, 90, 69, 148, 32, 19, 166, 4, 120, 103, 44, 35, 108, 50, 149,
    165, 40, 202, 157, 67, 77, 170, 132, 45, 191, 174, 124, 130, 5, 239, 207,
    17, 203, 180, 75, 236, 30, 178, 236, 54, 96, 233, 151, 76, 180, 176, 140,
    0, 127, 163, 78, 235, 144, 32, 248, 89, 139, 30, 130, 149, 98, 124, 4,
    13, 65, 64, 93, 229, 73, 50, 114, 62, 218, 154, 99, 4, 9, 14, 38,
    189, 89, 26, 12, 186, 214, 232, 233, 195, 128, 210, 29, 127, 14, 226, 179,
    156, 33, 99, 73, 201, 238, 33, 3, 211, 220, 243, 178, 130, 38, 1, 161,
    159, 153, 224, 180, 95, 101, 47, 83, 181, 25, 242, 155, 4, 194, 219, 138,
    8, 11, 30, 34, 177, 214, 77, 186, 249, 45, 67, 230, 222, 109, 94, 136,
    160, 154, 215, 67, 109, 53, 218, 14, 195, 235, 74, 101, 74, 243, 40, 159,
    71, 1, 121, 79, 240, 93, 31, 56, 245, 72, 134, 168, 139, 129, 42, 164,
    90, 142, 6];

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
    expr n = size_of[zstd::decompress[PACKED[..], out[..]]];
    test::eq[n, 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
}

func test_output_too_small[] {
    mut out: array[u8, 1500];
    test::eq[size_of[zstd::decompress[PACKED[..], out[..]]], 1500];
    over[n = 0 until 1500] {
        match zstd::decompress[PACKED[..], out[0 until n]] {
            Ok[k] => { test::check[false, "wrote past its output"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says that dst is too small"]; },
        };
    };
}

func test_truncated[] {
    mut out: array[u8, 1600];
    over[n = 0 until PACKED.len] {
        test::check[size_of[zstd::decompress[PACKED[0 until n], out[..]]] != 1500, "half a file is not a file"];
    };
}

func test_damaged[] {
    mut out: array[u8, 1600];
    mut bad = PACKED;
    over[k = 0 until PACKED.len] {
        over[b = 0 until 8] {
            set bad[k] = PACKED[k] ^^ ((1 << b) as u8);
            expr n = size_of[zstd::decompress[bad[..], out[..]]];
            test::check[n <= 1600, "stays inside its output"];
        };
        set bad[k] = PACKED[k];
    };
}

func round_trip[src: slice[u8], level: i64] {
    mut packed: array[u8, 90000];
    mut back: array[u8, 40000];
    mut work: array[u32, 49152];
    expr n = size_of[zstd::compress[src, packed[..], work[..], level]];
    test::check[n >= 0 && n <= zstd::max_compressed_len[src.len as i64], "fits the bound"];
    if[n < 0] { return; };
    test::eq[size_of[zstd::decompress[packed[0 until n], back[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    // one byte less must be refused, not overrun
    test::eq[size_of[zstd::compress[src, packed[0 until n - 1], work[..], level]], 0 - 1];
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

const TWO_FRAMES: array[u8, 55] = [
    40, 181, 47, 253, 36, 30, 109, 0, 0, 56, 104, 101, 108, 108, 111, 32,
    33, 1, 0, 169, 75, 17, 95, 89, 154, 200, 80, 42, 77, 24, 3, 0,
    0, 0, 97, 98, 99, 40, 181, 47, 253, 36, 5, 41, 0, 0, 97, 103,
    97, 105, 110, 44, 86, 87, 118];

const WITH_DICTIONARY: array[u8, 26] = [
    40, 181, 47, 253, 35, 165, 127, 9, 91, 30, 109, 0, 0, 56, 104, 101,
    108, 108, 111, 32, 33, 1, 0, 169, 75, 17];

// level 1 cuts a whole block where its bytes become others: at a quarter, at
// half, at three quarters, or not at all
func test_blocks_of_two_kinds[] {
    mut data: array[u8, 140000];
    mut out: array[u8, 160000];
    mut back: array[u8, 140000];
    mut work: array[u32, 200000];
    over[turn = 1 until 5] {
        noise[data[..]];
        expr first = turn * 32768;
        over[k = 0 until 140000] {
            if[k < first] { set data[k] = data[k] & 7; } else { set data[k] = (data[k] & 7) + 96; };
        };
        expr n = size_of[zstd::compress[data[..], out[..], work[..], 1]];
        // three bits a byte; one code for both kinds would take four
        test::check[n > 50000 && n < 58000, "each kind has a code of its own"];
        test::check[size_of[zstd::decompress[out[0 until n], back[..]]] == 140000, "length"];
        test::check[same[data[..], back[..]], "content"];
    };
}

func test_several_frames[] {
    mut out: array[u8, 64];
    test::eq[size_of[zstd::decompress[TWO_FRAMES[..], out[..]]], 35];
    test::eq_str[out[0 until 35] as str, "hello hello hello hello hello!again"];
}

func test_errors[] {
    mut out: array[u8, 1600];
    match zstd::decompress[WITH_DICTIONARY[..], out[..]] {
        Ok[n] => { test::check[false, "decoded without its dictionary"]; },
        Err[e] => { test::check[e == error::CompError.InvalidDictionary, "asks for the dictionary"]; },
    };
    mut bad = PACKED;
    set bad[PACKED.len - 1] = bad[PACKED.len - 1] ^^ 1;
    match zstd::decompress[bad[..], out[..]] {
        Ok[n] => { test::check[false, "a wrong checksum passed"]; },
        Err[e] => { test::check[e == error::CompError.BadChecksum, "checks the content"]; },
    };
}

// Blocks of one byte over and over take four bytes each; output that ends
// anywhere inside one is refused like any other that is too small.
func test_no_room_for_a_run[] {
    mut data: array[u8, 400000];
    mut packed: array[u8, 64];
    mut work: array[u32, 49152];
    expr n = size_of[zstd::compress[data[..], packed[..], work[..], 1]];
    test::check[n > 18, "several blocks"];
    over[cap = 0 until n] {
        test::eq[size_of[zstd::compress[data[..], packed[0 until cap], work[..], 1]], 0 - 1];
    };
    test::eq[size_of[zstd::compress[data[..], packed[0 until n], work[..], 1]], n];
}

// a level outside 1 to 9 is brought inside
func test_levels_outside[] {
    mut data: array[u8, 200000];
    fill[data[..]];
    mut packed: array[u8, 200000];
    mut work: array[u32, 262144];
    expr small = size_of[zstd::compress[data[..], packed[..], work[..], 9]];
    expr fast  = size_of[zstd::compress[data[..], packed[..], work[..], 1]];
    test::check[small > 0 && small < fast, "level 9 packs best"];
    over[level = 10 until 14] { test::eq[size_of[zstd::compress[data[..], packed[..], work[..], level]], small]; };
    over[level = -3 until 1] { test::eq[size_of[zstd::compress[data[..], packed[..], work[..], level]], fast]; };
}

// A first block with one match, too short to pay, is stored as it is: what the
// packer remembers of it must not reach the next, which begins with the same distance.
func test_distances_after_a_stored_block[] {
    mut data: array[u8, 140000];
    mut packed: array[u8, 160000];
    mut back: array[u8, 140000];
    mut work: array[u32, 262144];
    mut stored: i64 = 0;
    over[len = 8 until 17] {
        noise[data[..]];
        over[k = 0 until len] { set data[250 + k] = data[50 + k]; };
        over[k = 131072 + 4 until 140000] { if[k % 500 > 5] { set data[k] = data[k - 200]; }; };
        over[level = 1 until 6] {
            expr n = size_of[zstd::compress[data[..], packed[..], work[..], level]];
            test::check[n > 0, "packs"];
            set stored += (((packed[9] >> 1) & 3) == 0) as i64;
            test::eq[size_of[zstd::decompress[packed[0 until n], back[..]]], 140000];
            test::check[same[back[..], data[..]], "comes back as it was"];
        };
    };
    test::check[stored > 0, "some of the first blocks are stored"];
}
