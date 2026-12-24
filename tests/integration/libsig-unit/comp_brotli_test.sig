// std::comp::brotli: files Google's encoder made, round trips, and damaged input.
// flags: --test
// args: -q
// expect-out: test result: ok. 9 passed; 0 failed; 0 filtered out
use[std::comp::error];
use[std::comp::brotli];

const PACKED: array[u8, 333] = [
    27, 219, 5, 32, 28, 135, 113, 76, 178, 162, 136, 157, 233, 5, 113, 182,
    84, 229, 106, 227, 16, 16, 124, 248, 86, 120, 11, 131, 89, 44, 49, 80,
    210, 114, 66, 235, 191, 13, 19, 232, 170, 168, 87, 62, 27, 74, 21, 6,
    107, 208, 33, 108, 102, 191, 64, 216, 135, 21, 243, 75, 255, 136, 18, 93,
    100, 241, 202, 130, 105, 242, 239, 99, 178, 31, 114, 21, 173, 18, 188, 254,
    176, 118, 144, 101, 171, 246, 13, 121, 254, 180, 248, 162, 119, 14, 190, 105,
    141, 109, 147, 146, 116, 152, 129, 140, 140, 101, 231, 197, 106, 233, 118, 112,
    150, 81, 155, 37, 88, 21, 137, 249, 99, 153, 189, 54, 213, 1, 44, 116,
    169, 244, 160, 162, 164, 132, 138, 120, 124, 246, 28, 98, 94, 199, 185, 132,
    228, 105, 41, 122, 229, 85, 36, 28, 130, 212, 147, 166, 155, 70, 44, 62,
    134, 32, 101, 185, 94, 155, 130, 255, 202, 222, 65, 211, 75, 87, 187, 174,
    57, 192, 139, 194, 224, 72, 8, 37, 122, 151, 20, 34, 98, 78, 161, 95,
    122, 175, 162, 17, 134, 210, 94, 210, 21, 234, 23, 216, 199, 203, 124, 15,
    90, 93, 199, 1, 105, 248, 21, 196, 108, 120, 85, 189, 213, 130, 75, 224,
    156, 211, 52, 154, 93, 114, 93, 248, 106, 115, 139, 171, 30, 96, 159, 4,
    146, 123, 227, 32, 202, 42, 56, 54, 150, 6, 136, 209, 238, 26, 70, 120,
    199, 36, 161, 46, 197, 89, 107, 104, 148, 27, 89, 72, 194, 141, 46, 184,
    193, 101, 212, 6, 246, 132, 72, 125, 141, 23, 88, 143, 100, 15, 148, 135,
    81, 71, 142, 247, 4, 250, 208, 215, 51, 51, 234, 159, 104, 161, 242, 75,
    220, 107, 21, 100, 16, 244, 209, 232, 97, 251, 165, 11, 161, 254, 66, 244,
    50, 201, 105, 144, 53, 222, 7, 93, 208, 58, 20, 244, 63];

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
    mut work: array[u32, 32768];
    mut want: array[u8, 1500];
    mut out: array[u8, 1600];
    fill[want[..]];
    expr n = size_of[brotli::decompress[PACKED[..], out[..], work[..]]];
    test::eq[n, 1500];
    test::check[same[out[0 until 1500], want[..]], "the bytes that went in"];
}

func test_output_too_small[] {
    mut work: array[u32, 32768];
    mut out: array[u8, 1500];
    test::eq[size_of[brotli::decompress[PACKED[..], out[..], work[..]]], 1500];
    over[n = 0 until 1500] {
        match brotli::decompress[PACKED[..], out[0 until n], work[..]] {
            Ok[k] => { test::check[false, "wrote past its output"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says that dst is too small"]; },
        };
    };
}

func test_truncated[] {
    mut work: array[u32, 32768];
    mut out: array[u8, 1600];
    over[n = 0 until PACKED.len] {
        test::check[size_of[brotli::decompress[PACKED[0 until n], out[..], work[..]]] != 1500, "half a file is not a file"];
    };
}

func test_damaged[] {
    mut work: array[u32, 32768];
    mut out: array[u8, 1600];
    mut bad = PACKED;
    over[k = 0 until PACKED.len] {
        over[b = 0 until 8] {
            set bad[k] = PACKED[k] ^^ ((1 << b) as u8);
            expr n = size_of[brotli::decompress[bad[..], out[..], work[..]]];
            test::check[n <= 1600, "stays inside its output"];
        };
        set bad[k] = PACKED[k];
    };
}

func round_trip[src: slice[u8], level: i64] {
    mut packed: array[u8, 90000];
    mut back: array[u8, 40000];
    mut work: array[u32, 49152];
    mut room: array[u32, 32768];
    expr n = size_of[brotli::compress[src, packed[..], work[..], level]];
    test::check[n >= 0 && n <= brotli::max_compressed_len[src.len as i64], "fits the bound"];
    if[n < 0] { return; };
    test::eq[size_of[brotli::decompress[packed[0 until n], back[..], room[..]]], src.len as i64];
    test::check[same[back[0 until src.len], src], "comes back as it was"];
    // one byte less must be refused, not overrun
    test::eq[size_of[brotli::compress[src, packed[0 until n - 1], work[..], level]], 0 - 1];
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

// a block that does not fit is not made good by a later one that does
func test_no_room_for_the_first_block[] {
    mut data: array[u8, 200000];
    mut out: array[u8, 220000];
    mut work: array[u32, 400000];
    // any byte, then only two of them, both with a match every 64 bytes:
    // enough of a difference for blocks of their own
    noise[data[..]];
    over[k = 100000 until 200000] { set data[k] = data[k] & 1; };
    over[k = 1 until 3125] { over[i = 0 until 8] { set data[k * 64 + i] = data[k * 64 - 64 + i]; }; };
    expr whole = size_of[brotli::compress[data[..], out[..], work[..], 9]];
    test::check[whole > 90000 && whole < 125000, "noise stays, the rest goes"];
    // the first block alone takes most of it
    over[k = 1 until 5] {
        match brotli::compress[data[..], out[0 until whole * k / 5], work[..], 9] {
            Ok[n] => { test::check[false, "said to fit"]; },
            Err[e] => { test::check[e == error::CompError.OutputTooSmall, "says so"]; },
        };
    };
}

const WITH_WORDS: array[u8, 24] = [
    27, 71, 0, 176, 36, 0, 18, 152, 96, 132, 129, 13, 56, 148, 48, 192,
    112, 248, 215, 1, 223, 234, 73, 29];

func test_static_dictionary[] {
    mut work: array[u32, 32768];
    mut out: array[u8, 80];
    test::eq[size_of[brotli::decompress[WITH_WORDS[..], out[..], work[..]]], 72];
    test::eq_str[out[0 until 72] as str, "The international government information about education and development"];
}

func test_scratch_too_small[] {
    mut work: array[u32, 100];
    mut out: array[u8, 1600];
    match brotli::decompress[PACKED[..], out[..], work[..]] {
        Ok[n] => { test::check[false, "worked without work"]; },
        Err[e] => { test::check[e == error::CompError.ScratchTooSmall, "says so"]; },
    };
}

func test_command_table[] {
    over[c = 0 until 704] {
        expr insert = (brotli::CELL_INSERT[c >> 6] as i64) + ((c >> 3) & 7);
        expr copied = (brotli::CELL_COPY[c >> 6] as i64) + (c & 7);
        expr a      = brotli::INSERT_BITS[insert] as i64;
        expr b      = brotli::COPY_BITS[copied] as i64;
        expr want   = (brotli::INSERT_BASE[insert] as i64) | ((brotli::COPY_BASE[copied] as i64) << 16) | (a << 32) | (b << 40) |
            ((a + b) << 48);
        test::eq[brotli::COMMANDS[c] as i64, want];
    };
}
