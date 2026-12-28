// std::comp checksums: IEEE / Castagnoli CRC-32, Adler-32 and xxHash vectors.
// flags: --test
// args: -q
// expect-out: test result: ok. 8 passed; 0 failed; 0 filtered out
use[std::comp::checksum];

func test_crc[] {
    test::eq[checksum::crc32["123456789" as slice[u8]] as i64, 3421780262 as i64];
    test::eq[checksum::crc32c["123456789" as slice[u8]] as i64, 3808858755 as i64];
    test::eq[checksum::crc32["" as slice[u8]] as i64, 0];
    test::eq[checksum::crc32c["" as slice[u8]] as i64, 0];
}

func test_crc64[] {
    test::check[checksum::crc64["123456789" as slice[u8]] == 0x995DC9BBDF1939FA, "the check value of CRC-64/XZ"];
    test::check[checksum::crc64["" as slice[u8]] == 0, "nothing sums to nothing"];
}

// It goes 16 bytes at a time from 4096 on. The sums are from a program that goes bit by bit.
func test_crc64_long[] {
    mut data: array[u8, 5000];
    over[i = 0 until 5000] { set data[i] = ((i * 7 + (i >> 8) * 13) & 255) as u8; };
    test::check[checksum::crc64[data[0 until 4095]] == 0x909C2242E760C9A7, "4095 bytes"];
    test::check[checksum::crc64[data[0 until 4096]] == 0xD2AD6189234A7A8B, "4096 bytes"];
    test::check[checksum::crc64[data[0 until 4097]] == 0xB6597B00034DD799, "4097 bytes"];
    test::check[checksum::crc64[data[0 until 4103]] == 0x516D7E79A8BA3F2B, "4103 bytes"];
    test::check[checksum::crc64[data[0 until 4111]] == 0x10EC381CEC95658D, "4111 bytes"];
    test::check[checksum::crc64[data[0 until 4112]] == 0x2BAD3A12A3D65196, "4112 bytes"];
    test::check[checksum::crc64[data[0 until 5000]] == 0xAB26819C837B7CC6, "5000 bytes"];
    test::check[checksum::crc64[data[3 until 4500]] == 0x2E2E0E54644083D4, "off a word"];
}

func test_adler[] {
    test::eq[checksum::adler32["Wikipedia" as slice[u8]] as i64, 300286872];
    test::eq[checksum::adler32["" as slice[u8]] as i64, 1];
}

func test_xxh32[] {
    test::eq[checksum::xxh32["" as slice[u8], 0] as i64, 0x02CC5D05 as i64];
    test::eq[checksum::xxh32["123456789" as slice[u8], 0] as i64, 0x937BAD67 as i64];
}

func test_xxh64[] {
    test::eq[checksum::xxh64["" as slice[u8], 0] as[truncate, i64], 0xEF46DB3751D8E999 as[truncate, i64]];
    test::eq[checksum::xxh64["123456789" as slice[u8], 0] as[truncate, i64], 0x8CB841DB40E6AE83 as[truncate, i64]];
}

func test_xxh_long[] {
    mut input: array[u8, 257];
    over[i = 0 until 257] {
        set input[i] = ((i * 13 + 7) & 255) as u8;
    };
    test::eq[checksum::xxh32[input[..], 0] as i64, 0x83FD549E as i64];
    test::eq[checksum::xxh64[input[..], 0] as[truncate, i64], 0x5596F7838D30597C as[truncate, i64]];
}

func test_crc_slicing[] {
    mut input: array[u8, 1031];
    over[i = 0 until 1031] {
        set input[i] = ((i * 31 + 5) & 255) as u8;
    };
    // the table path agrees with the bitwise reference at every length/offset
    over[n = 0 until 40] {
        expr s = input[n until 1031 - n * 7];
        test::check[checksum::crc32[s] == checksum::crc32_poly[s, 3988292384], "crc32 slice8"];
        test::check[checksum::crc32c[s] == checksum::crc32_poly[s, 2197175160], "crc32c slice8"];
    };
    // streaming in uneven chunks equals one shot
    mut c = checksum::crc32_start[];
    set c = checksum::crc32_update[c, input[0 until 3]];
    set c = checksum::crc32_update[c, input[3 until 500]];
    set c = checksum::crc32_update[c, input[500 until 1031]];
    test::check[checksum::crc32_finish[c] == checksum::crc32[input[..]], "crc32 stream"];
    mut q = checksum::crc32_start[];
    set q = checksum::crc32c_update[q, input[0 until 9]];
    set q = checksum::crc32c_update[q, input[9 until 1031]];
    test::check[checksum::crc32_finish[q] == checksum::crc32c[input[..]], "crc32c stream"];
}
