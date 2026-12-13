// std::comp pull-based IO inflater and encoder: bounded input/output working sets.
// flags: --test
// args: -q
// expect-out: test result: ok. 7 passed; 0 failed; 0 filtered out
use[std::comp::stream];
use[std::comp::deflate];
use[std::comp::gzip];
use[std::comp::zlib];
use[std::comp::checksum];
use[std::io::reader];
use[std::io::writer];

store short_source {
    data: slice[u8];
    mut pos: i64;
}

private @unsafe func short_read[impl: i64, buf: i64, len: i64] return[i64] {
    expr source = bitcast[impl, ptr[short_source]];
    mut count = len;
    if[count > 7] { set count = 7; };
    expr remaining = (source.data.len as i64) - source.pos;
    if[count > remaining] { set count = remaining; };
    if[count <= 0] { return 0; };
    @unsafe {
        expr destination = bitcast[buf, ptr[u8]];
        expr origin = bitcast[addr[source.data[source.pos]], ptr[u8]];
        over[i = 0 until count] { set destination[i] = origin[i]; };
    };
    set source.pos += count;
    return count;
}

store short_sink {
    buf: i64;
    cap: i64;
    mut used: i64;
}

private @unsafe func short_write[impl: i64, buf: i64, len: i64] return[i64] {
    expr sink = bitcast[impl, ptr[short_sink]];
    mut count = len;
    if[count > 5] { set count = 5; };
    if[count > sink.cap - sink.used] { set count = sink.cap - sink.used; };
    if[count <= 0] { return 0; };
    @unsafe {
        expr destination = bitcast[sink.buf + sink.used, ptr[u8]];
        expr origin = bitcast[buf, ptr[u8]];
        over[i = 0 until count] { set destination[i] = origin[i]; };
    };
    set sink.used += count;
    return count;
}

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] { return false; };
    };
    return true;
}

func decode_case[packed: slice[u8], plain: slice[u8], kind: i64] return[bool] {
    mut output: array[u8, 50000];
    mut window: array[u8, 32768];
    mut source: reader::source;
    mut input: reader::reader;
    mut sink: writer::sink;
    mut destination: writer::writer;
    @unsafe {
        set source = reader::source_new[bitcast[addr[packed[0]], i64], packed.len as i64];
        set sink = writer::sink_new[bitcast[addr[output[0]], i64], 50000];
        set input = reader::source_reader[bitcast[addr[source], i64]];
        set destination = writer::sink_writer[bitcast[addr[sink], i64]];
    };
    mut result: i64 = -1;
    if[kind == 0] {
        match stream::deflate_decompress_io[input, destination, window[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    } else if[kind == 1] {
        match stream::zlib_decompress_io[input, destination, window[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    } else {
        match stream::gzip_decompress_io[input, destination, window[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    };
    return result == (plain.len as i64) && sink.used[] == result && same[output[0 until (result as u64)], plain];
}

func encode_case[plain: slice[u8], kind: i64] return[bool] {
    mut first: array[u8, 256];
    mut second: array[u8, 256];
    mut table: array[i64, 4096];
    mut packed: array[u8, 65536];
    mut source: reader::source;
    mut input: reader::reader;
    mut sink: writer::sink;
    mut destination: writer::writer;
    @unsafe {
        set source = reader::source_new[bitcast[addr[plain[0]], i64], plain.len as i64];
        set sink = writer::sink_new[bitcast[addr[packed[0]], i64], 65536];
        set input = reader::source_reader[bitcast[addr[source], i64]];
        set destination = writer::sink_writer[bitcast[addr[sink], i64]];
    };
    mut result: i64 = -1;
    if[kind == 0] {
        match stream::deflate_compress_io[input, destination, first[..], second[..], table[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    } else if[kind == 1] {
        match stream::zlib_compress_io[input, destination, first[..], second[..], table[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    } else {
        match stream::gzip_compress_io[input, destination, first[..], second[..], table[..]] {
            Ok[n] => { set result = n; },
            Err[e] => { return false; },
        };
    };
    if[result <= 0 || result != sink.used[]] { return false; };
    // Validate the emitted stream with the separate slice-based decoders too.
    mut decoded: array[u8, 50000];
    mut decoded_len: i64 = -1;
    if[kind == 0] {
        match deflate::decompress[packed[0 until (result as u64)], decoded[..]] {
            Ok[n] => { set decoded_len = n; },
            Err[e] => { return false; },
        };
    } else if[kind == 1] {
        match zlib::decompress[packed[0 until (result as u64)], decoded[..]] {
            Ok[n] => { set decoded_len = n; },
            Err[e] => { return false; },
        };
    } else {
        match gzip::decompress[packed[0 until (result as u64)], decoded[..]] {
            Ok[n] => { set decoded_len = n; },
            Err[e] => { return false; },
        };
    };
    return decoded_len == (plain.len as i64) &&
        same[decoded[0 until (decoded_len as u64)], plain] &&
        decode_case[packed[0 until (result as u64)], plain, kind];
}

func test_incremental_wrappers[] {
    expr phrase: str = "pull based compression IO keeps only a sliding history window; ";
    mut plain: array[u8, 50000];
    over[i = 0 until 50000] {
        set plain[i] = phrase[i % (phrase.len as i64)];
    };
    mut table: array[i64, 4096];
    mut raw: array[u8, 4096];
    mut wrapped_zlib: array[u8, 4096];
    mut wrapped_gzip: array[u8, 4096];
    match deflate::compress[plain[..], raw[..], table[..]] {
        Ok[n] => { test::check[decode_case[raw[0 until (n as u64)], plain[..], 0], "raw DEFLATE streamed beyond ring wrap"]; },
        Err[e] => { test::check[false, "raw DEFLATE fixture encode"]; },
    };
    match zlib::compress[plain[..], wrapped_zlib[..], table[..]] {
        Ok[n] => { test::check[decode_case[wrapped_zlib[0 until (n as u64)], plain[..], 1], "zlib streamed checksum and ring wrap"]; },
        Err[e] => { test::check[false, "zlib fixture encode"]; },
    };
    match gzip::compress[plain[..], wrapped_gzip[..], table[..]] {
        Ok[n] => { test::check[decode_case[wrapped_gzip[0 until (n as u64)], plain[..], 2], "gzip streamed checksum and ring wrap"]; },
        Err[e] => { test::check[false, "gzip fixture encode"]; },
    };
}

func test_incremental_encoders[] {
    expr phrase: str = "streaming encoder keeps a pair of bounded input chunks; ";
    mut plain: array[u8, 50000];
    over[i = 0 until 50000] {
        set plain[i] = phrase[i % (phrase.len as i64)];
    };
    test::check[encode_case[plain[..], 0], "raw fixed-Huffman block stream"];
    test::check[encode_case[plain[..], 1], "zlib fixed-Huffman block stream"];
    test::check[encode_case[plain[..], 2], "gzip fixed-Huffman block stream"];
}

func test_incremental_large_output[] {
    mut plain: array[u8, 50000];
    mut state: u32 = 305419896;
    over[i = 0 until 50000] {
        set state = state ^^ (state << 13);
        set state = state ^^ (state >> 17);
        set state = state ^^ (state << 5);
        set plain[i] = (state & 255) as u8;
    };
    test::check[encode_case[plain[..], 0], "raw writer buffer refills on incompressible data"];
    test::check[encode_case[plain[..], 1], "zlib writer buffer and checksum on incompressible data"];
    test::check[encode_case[plain[..], 2], "gzip writer buffer and checksum on incompressible data"];
}

func test_gzip_optional_fields[] {
    expr phrase: str = "gzip metadata fields survive pull decoding";
    mut plain: array[u8, 42];
    over[i = 0 until 42] { set plain[i] = phrase[i]; };
    mut base: array[u8, 160];
    mut table: array[i64, 4096];
    mut base_len: i64 = 0;
    match gzip::compress[plain[..], base[..], table[..]] {
        Ok[n] => { set base_len = n; },
        Err[e] => { test::check[false, "optional gzip source fixture"]; return; },
    };
    mut extended: array[u8, 256];
    over[i = 0 until 10] { set extended[i] = base[i]; };
    set extended[3] = 30; // FHCRC | FCOMMENT | FNAME | FEXTRA
    mut at: i64 = 10;
    set extended[at] = 3;
    set extended[at + 1] = 0;
    set at += 2;
    set extended[at] = 97;
    set extended[at + 1] = 98;
    set extended[at + 2] = 99;
    set at += 3;
    set extended[at] = 102;
    set extended[at + 1] = 105;
    set extended[at + 2] = 108;
    set extended[at + 3] = 101;
    set extended[at + 4] = 0;
    set at += 5;
    set extended[at] = 110;
    set extended[at + 1] = 111;
    set extended[at + 2] = 116;
    set extended[at + 3] = 101;
    set extended[at + 4] = 0;
    set at += 5;
    expr header_crc = checksum::crc32[extended[0 until (at as u64)]];
    set extended[at] = (header_crc & 255) as u8;
    set extended[at + 1] = ((header_crc >> 8) & 255) as u8;
    set at += 2;
    over[i = 10 until base_len] {
        set extended[at] = base[i];
        set at += 1;
    };
    test::check[decode_case[extended[0 until (at as u64)], plain[..], 2], "gzip extra/name/comment/header CRC"];
}

func test_stream_trailing_and_checksum_errors[] {
    mut plain: array[u8, 48];
    over[i = 0 until 48] { set plain[i] = ((i * 7) & 255) as u8; };
    mut raw: array[u8, 128];
    mut gzip_data: array[u8, 160];
    mut table: array[i64, 4096];
    match deflate::compress[plain[..], raw[..], table[..]] {
        Ok[n] => {
            set raw[n] = 99;
            test::check[!decode_case[raw[0 until ((n + 1) as u64)], plain[..], 0], "raw trailing byte rejected"];
        },
        Err[e] => { test::check[false, "raw trailing fixture"]; },
    };
    match gzip::compress[plain[..], gzip_data[..], table[..]] {
        Ok[n] => {
            set gzip_data[n - 8] = gzip_data[n - 8] ^^ 1;
            test::check[!decode_case[gzip_data[0 until (n as u64)], plain[..], 2], "gzip content checksum verified"];
        },
        Err[e] => { test::check[false, "gzip checksum fixture"]; },
    };
}

func test_short_read_and_write[] {
    expr phrase: str = "short reader and writer callbacks are supported; ";
    mut plain: array[u8, 1200];
    over[i = 0 until 1200] { set plain[i] = phrase[i % (phrase.len as i64)]; };
    mut source_state = short_source[data = plain[..], pos = 0];
    mut input: reader::reader;
    mut compressed: array[u8, 1800];
    mut compressed_state: short_sink;
    mut output: writer::writer;
    mut first: array[u8, 32768];
    mut second: array[u8, 32768];
    mut table: array[i64, 4096];
    @unsafe {
        set compressed_state = short_sink[buf = bitcast[addr[compressed[0]], i64], cap = 1800, used = 0];
        set input = reader::reader_new[bitcast[addr[source_state], i64], short_read];
        set output = writer::writer_new[bitcast[addr[compressed_state], i64], short_write];
    };
    match stream::gzip_compress_io[input, output, first[..], second[..], table[..]] {
        Ok[n] => { test::eq[n, compressed_state.used]; },
        Err[e] => { test::check[false, "gzip encoder accepts short reads and writes"]; return; },
    };

    mut packed_state = short_source[data = compressed[0 until (compressed_state.used as u64)], pos = 0];
    mut decoded: array[u8, 1200];
    mut decoded_state: short_sink;
    mut packed_reader: reader::reader;
    mut decoded_writer: writer::writer;
    mut window: array[u8, 32768];
    @unsafe {
        set decoded_state = short_sink[buf = bitcast[addr[decoded[0]], i64], cap = 1200, used = 0];
        set packed_reader = reader::reader_new[bitcast[addr[packed_state], i64], short_read];
        set decoded_writer = writer::writer_new[bitcast[addr[decoded_state], i64], short_write];
    };
    match stream::gzip_decompress_io[packed_reader, decoded_writer, window[..]] {
        Ok[n] => {
            test::eq[n, 1200];
            test::eq[decoded_state.used, 1200];
            test::check[same[decoded[..], plain[..]], "gzip round trip over short IO callbacks"];
        },
        Err[e] => { test::check[false, "gzip decoder accepts short reads and writes"]; },
    };
}

func test_dynamic_and_stored_io_decode[] {
    mut dynamic: array[u8, 60] = [11, 201, 72, 85, 40, 44, 205, 76, 206, 86, 72, 42,
        202, 47, 207, 83, 72, 203, 175, 80, 200, 42, 205, 45, 40, 86, 200, 47,
        75, 45, 82, 40, 1, 74, 231, 36, 86, 85, 42, 164, 228, 167, 235, 41, 132,
        140, 42, 30, 85, 60, 170, 120, 84, 177, 158, 130, 171, 159, 11, 0];
    expr phrase: str = "The quick brown fox jumps over the lazy dog. ";
    mut dynamic_plain: array[u8, 1083];
    over[i = 0 until 1080] { set dynamic_plain[i] = phrase[i % 45]; };
    set dynamic_plain[1080] = 69;
    set dynamic_plain[1081] = 78;
    set dynamic_plain[1082] = 68;
    test::check[decode_case[dynamic[..], dynamic_plain[..], 0], "dynamic Huffman pull decode"];

    mut stored: array[u8, 44] = [1, 39, 0, 216, 255,
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
        31, 32, 33, 34, 35, 36, 37, 38, 39];
    mut stored_plain: array[u8, 39];
    over[i = 0 until 39] { set stored_plain[i] = (i + 1) as u8; };
    test::check[decode_case[stored[..], stored_plain[..], 0], "stored block pull decode"];
}
