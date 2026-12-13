// std::comp bounded reader/writer bridges over the libsig IO interfaces.
// flags: --test
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[std::comp::stream];
use[std::comp::error];
use[std::io::reader];
use[std::io::writer];

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] { return false; };
    };
    return true;
}

func test_gzip_reader_writer[] {
    expr phrase: str = "reader and writer adapters use caller-owned staging buffers; ";
    mut source_data: array[u8, 1800];
    over[i = 0 until 1800] {
        set source_data[i] = phrase[i % (phrase.len as i64)];
    };
    mut input_scratch: array[u8, 2000];
    mut packed: array[u8, 2200];
    mut packed_sink: writer::sink;
    mut source: reader::source;
    mut packed_writer: writer::writer;
    mut source_reader: reader::reader;
    @unsafe {
        set source = reader::source_new[bitcast[addr[source_data[0]], i64], 1800];
        set packed_sink = writer::sink_new[bitcast[addr[packed[0]], i64], 2200];
        set source_reader = reader::source_reader[bitcast[addr[source], i64]];
        set packed_writer = writer::sink_writer[bitcast[addr[packed_sink], i64]];
    };
    mut table: array[i64, 4096];
    match stream::gzip_compress[source_reader, packed_writer, input_scratch[..], packed[..], table[..]] {
        Ok[n] => { test::eq[n, packed_sink.used[]]; },
        Err[e] => { test::check[false, "gzip reader/writer encode"]; },
    };

    mut compressed_scratch: array[u8, 2200];
    mut output_scratch: array[u8, 1800];
    mut decoded: array[u8, 1800];
    mut decoded_sink: writer::sink;
    mut packed_source: reader::source;
    mut packed_reader: reader::reader;
    mut decoded_writer: writer::writer;
    @unsafe {
        set packed_source = reader::source_new[bitcast[addr[packed[0]], i64], packed_sink.used[]];
        set decoded_sink = writer::sink_new[bitcast[addr[decoded[0]], i64], 1800];
        set packed_reader = reader::source_reader[bitcast[addr[packed_source], i64]];
        set decoded_writer = writer::sink_writer[bitcast[addr[decoded_sink], i64]];
    };
    match stream::gzip_decompress[packed_reader, decoded_writer, compressed_scratch[..], output_scratch[..]] {
        Ok[n] => {
            test::eq[n, 1800];
            test::eq[decoded_sink.used[], 1800];
            test::check[same[source_data[..], decoded[..]], "gzip reader/writer roundtrip"];
        },
        Err[e] => { test::check[false, "gzip reader/writer decode"]; },
    };
}

func test_scratch_limit[] {
    mut source_data: array[u8, 32] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
        17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32];
    mut packed: array[u8, 1];
    mut tiny: array[u8, 4];
    mut tiny_table: array[i64, 4096];
    mut source: reader::source;
    mut r: reader::reader;
    mut sink: writer::sink;
    mut w: writer::writer;
    @unsafe {
        set source = reader::source_new[bitcast[addr[source_data[0]], i64], 32];
        set sink = writer::sink_new[bitcast[addr[packed[0]], i64], 1];
        set r = reader::source_reader[bitcast[addr[source], i64]];
        set w = writer::sink_writer[bitcast[addr[sink], i64]];
    };
    match stream::gzip_compress[r, w, tiny[..], packed[..], tiny_table[..]] {
        Ok[n] => { test::check[false, "undersized input scratch accepted"]; },
        Err[e] => { test::check[e == error::CompError.ScratchTooSmall, "scratch limit error"]; },
    };
}
