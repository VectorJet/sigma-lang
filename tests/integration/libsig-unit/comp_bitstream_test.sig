// std::comp forward bitstream and canonical Huffman primitives.
// flags: --test
// args: -q
// expect-out: test result: ok. 3 passed; 0 failed; 0 filtered out
use[std::comp::bitstream];
use[std::comp::huffman];
use[std::comp::error];

func test_bits[] {
    mut bytes: array[u8, 4];
    mut w = bitstream::writer_new[bytes[..]];
    match w.write_bits[21, 5] { Ok[v] => {}, Err[e] => { test::check[false, "write five bits"]; }, };
    match w.write_bits[5, 3] { Ok[v] => {}, Err[e] => { test::check[false, "write three bits"]; }, };
    match w.align_byte[] { Ok[v] => {}, Err[e] => { test::check[false, "align writer"]; }, };
    match w.write_aligned_u16[0xBEEF] { Ok[v] => {}, Err[e] => { test::check[false, "write word"]; }, };
    test::eq[w.position_bytes[], 3];

    mut r = bitstream::reader_new[bytes[0 until 3]];
    match r.read_bits[5] { Ok[v] => { test::eq[v as i64, 21]; }, Err[e] => { test::check[false, "read five bits"]; }, };
    match r.read_bits[3] { Ok[v] => { test::eq[v as i64, 5]; }, Err[e] => { test::check[false, "read three bits"]; }, };
    r.align_byte[];
    match r.read_aligned_u16[] { Ok[v] => { test::eq[v as i64, 0xBEEF]; }, Err[e] => { test::check[false, "read word"]; }, };
    test::eq[r.position_bytes[], 3];
}

func test_bit_errors[] {
    mut data: array[u8, 1] = [255];
    mut r = bitstream::reader_new[data[..]];
    match r.read_bits[9] {
        Ok[v] => { test::check[false, "read past end accepted"]; },
        Err[e] => { test::check[e == error::CompError.Truncated, "reader truncation"]; },
    };
    mut short: array[u8, 0];
    mut w = bitstream::writer_new[short[..]];
    match w.write_bits[1, 1] {
        Ok[v] => { test::check[false, "write past end accepted"]; },
        Err[e] => { test::check[e == error::CompError.OutputTooSmall, "writer capacity"]; },
    };
}

func test_huffman[] {
    // Canonical codes: symbol 0 = 0, symbol 1 = 10, symbol 2 = 11.
    // The stream stores those code bits MSB-first, packed LSB-first per byte.
    mut lengths: array[u8, 3] = [1, 2, 2];
    mut tree = huffman::huffman_new[];
    match tree.build[lengths[..]] { Ok[n] => {}, Err[e] => { test::check[false, "build tree"]; }, };
    mut data: array[u8, 1] = [7]; // 1,1 (sym 2), 1,0 (sym 1), 0 (sym 0)
    mut r = bitstream::reader_new[data[..]];
    match tree.decode[r] { Ok[v] => { test::eq[v, 2]; }, Err[e] => { test::check[false, "decode symbol two"]; }, };
    match tree.decode[r] { Ok[v] => { test::eq[v, 1]; }, Err[e] => { test::check[false, "decode symbol one"]; }, };
    match tree.decode[r] { Ok[v] => { test::eq[v, 0]; }, Err[e] => { test::check[false, "decode symbol zero"]; }, };

    mut bad: array[u8, 3] = [1, 1, 1];
    mut invalid = huffman::huffman_new[];
    match invalid.build[bad[..]] {
        Ok[n] => { test::check[false, "oversubscribed tree accepted"]; },
        Err[e] => { test::check[e == error::CompError.CorruptData, "oversubscribed tree"]; },
    };
}
