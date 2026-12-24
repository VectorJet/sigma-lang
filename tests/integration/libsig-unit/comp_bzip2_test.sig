// std::comp::bzip2: files bzip2 made, round trips, and damaged input.
// flags: --test
// args: -q
// expect-out: test result: ok. 8 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::bzip2];

const PACKED: array[u8, 314] = [
    66, 90, 104, 57, 49, 65, 89, 38, 83, 89, 234, 41, 81, 190, 0, 2,
    185, 89, 128, 0, 16, 64, 4, 96, 0, 47, 231, 222, 192, 64, 1, 180,
    59, 64, 26, 158, 152, 133, 83, 33, 136, 201, 160, 217, 82, 49, 170, 122,
    131, 64, 2, 131, 70, 141, 6, 64, 104, 20, 149, 70, 80, 135, 162, 122,
    77, 169, 232, 64, 80, 92, 240, 242, 232, 179, 235, 109, 111, 125, 174, 60,
    117, 182, 112, 233, 173, 229, 98, 210, 171, 24, 190, 107, 5, 45, 58, 195,
    162, 242, 96, 188, 81, 241, 94, 88, 188, 203, 44, 238, 10, 119, 75, 43,
    37, 214, 73, 123, 155, 100, 176, 170, 11, 213, 162, 57, 21, 81, 102, 214,
    60, 153, 65, 33, 74, 66, 105, 179, 168, 20, 9, 221, 6, 236, 219, 110,
    6, 198, 85, 41, 26, 203, 217, 178, 39, 148, 52, 210, 44, 91, 180, 70,
    58, 92, 164, 164, 19, 28, 201, 111, 136, 104, 155, 193, 193, 241, 208, 147,
    192, 7, 190, 39, 204, 158, 3, 204, 92, 43, 150, 174, 42, 118, 139, 138,
    157, 78, 50, 200, 187, 1, 24, 75, 32, 178, 45, 128, 154, 240, 177, 69,
    21, 82, 34, 102, 198, 219, 51, 109, 200, 122, 200, 240, 79, 244, 158, 36,
    230, 167, 36, 243, 39, 246, 166, 135, 204, 93, 195, 232, 61, 213, 240, 255,
    201, 210, 142, 154, 237, 15, 117, 166, 155, 109, 182, 216, 219, 51, 110, 66,
    237, 83, 136, 115, 157, 161, 214, 31, 170, 157, 225, 244, 30, 97, 233, 61,
    117, 108, 190, 232, 211, 166, 89, 182, 159, 16, 230, 30, 209, 116, 139, 247,
    83, 160, 113, 115, 182, 155, 87, 36, 239, 71, 106, 157, 106, 125, 201, 248,
    46, 228, 138, 112, 161, 33, 212, 82, 163, 124];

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
    mut work: array[u32, 40000];
    mut want: array[u8, 1500];
    mut out: array[u8, 1600];
    fill[want[..]];
    expr n = size_of[bzip2::decompress[PACKED[..], out[..], work[..]]];
    test::eq[n, 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
}

func test_output_too_small[] {
    mut work: array[u32, 40000];
    mut out: array[u8, 1500];
    test::eq[size_of[bzip2::decompress[PACKED[..], out[..], work[..]]], 1500];
    over[n = 0 until 1500] {
        match bzip2::decompress[PACKED[..], out[0 until n], work[..]] {
            Ok[k] => { test::check[false, "wrote past its output"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says that dst is too small"]; },
        };
    };
}

func test_truncated[] {
    mut work: array[u32, 40000];
    mut out: array[u8, 1600];
    over[n = 0 until PACKED.len] {
        test::check[size_of[bzip2::decompress[PACKED[0 until n], out[..], work[..]]] != 1500, "half a file is not a file"];
    };
}

func test_damaged[] {
    mut work: array[u32, 40000];
    mut out: array[u8, 1600];
    mut bad = PACKED;
    over[k = 0 until PACKED.len] {
        over[b = 0 until 8] {
            set bad[k] = PACKED[k] ^^ ((1 << b) as u8);
            expr n = size_of[bzip2::decompress[bad[..], out[..], work[..]]];
            test::check[n <= 1600, "stays inside its output"];
        };
        set bad[k] = PACKED[k];
    };
}

func round_trip[src: slice[u8], level: i64] {
    mut packed: array[u8, 90000];
    mut back: array[u8, 40000];
    mut work: array[u32, 90000];
    mut room: array[u32, 40000];
    expr n = size_of[bzip2::compress[src, packed[..], work[..], level]];
    test::check[n >= 0 && n <= bzip2::max_compressed_len[src.len as i64], "fits the bound"];
    if[n < 0] { return; };
    test::eq[size_of[bzip2::decompress[packed[0 until n], back[..], room[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    // one byte less must be refused, not overrun
    test::eq[size_of[bzip2::compress[src, packed[0 until n - 1], work[..], level]], 0 - 1];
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
    round_trip[data[..], 9];
    round_trip[data[0 until 1], 9];
    round_trip[data[0 until 0], 9];
    noise[data[0 until 30000]];
    round_trip[data[..], 9];
    over[k = 0 until 40000] { set data[k] = 7; };
    round_trip[data[..], 9];

}

const TWO_STREAMS: array[u8, 86] = [
    66, 90, 104, 49, 49, 65, 89, 38, 83, 89, 130, 27, 186, 253, 0, 0,
    5, 17, 0, 96, 0, 2, 68, 160, 0, 48, 192, 4, 80, 201, 82, 39,
    112, 68, 162, 120, 187, 146, 41, 194, 132, 132, 16, 221, 215, 232, 66, 90,
    104, 57, 49, 65, 89, 38, 83, 89, 54, 76, 170, 14, 0, 0, 0, 1,
    0, 32, 161, 32, 0, 33, 140, 131, 52, 209, 8, 241, 119, 36, 83, 133,
    9, 3, 100, 202, 160, 224];

func test_several_streams[] {
    mut work: array[u32, 1000];
    mut out: array[u8, 64];
    test::eq[size_of[bzip2::decompress[TWO_STREAMS[..], out[..], work[..]]], 35];
    test::eq_str[out[0 until 35] as str, "hello hello hello hello hello!again"];
}

func test_scratch_too_small[] {
    mut work: array[u32, 100];
    mut out: array[u8, 1600];
    match bzip2::decompress[PACKED[..], out[..], work[..]] {
        Ok[n] => { test::check[false, "worked without work"]; },
        Err[e] => { test::check[e == error::CompError.ScratchTooSmall, "says so"]; },
    };
}

// Blocks whose rotations are hard to tell apart: few kinds of bytes, short
// periods with and without a flaw, and long runs, which the first step of the
// format leaves whole when the byte is the 251 that also counts them.
func test_alike_rotations[] {
    mut buf: array[u8, 20000];
    mut x: i64 = 99;
    over[n = 1 until 120] {
        expr period = n % 11 + 1;
        over[kinds = 1 until 4] {
            over[k = 0 until n] {
                set x      = (x * 1103515245 + 12345) & 0x7fffffff;
                set buf[k] = (((x >> 16) % kinds) * 100) as u8;
            };
            round_trip[buf[0 until n], 1];
            over[k = period until n] { set buf[k] = buf[k - period]; };
            round_trip[buf[0 until n], 1];
        };
    };
    over[k = 0 until 20000] { set buf[k] = 251; };
    round_trip[buf[..], 1];
    set buf[19000] = 7;
    set buf[3000]  = 252;
    round_trip[buf[..], 1];
    over[k = 0 until 20000] { set buf[k] = (97 + k % 9 % 4) as u8; };
    round_trip[buf[0 until 19998], 1];
    set buf[10000] = 0;
    round_trip[buf[..], 1];
}
