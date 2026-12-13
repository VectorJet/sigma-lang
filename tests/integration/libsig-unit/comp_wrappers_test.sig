// std::comp RFC 1950/1952 wrapper validation and checksum verification.
// flags: --test
// args: -q
// expect-out: test result: ok. 5 passed; 0 failed; 0 filtered out
use[std::comp::gzip];
use[std::comp::zlib];
use[std::comp::error];

func same[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] { return false; };
    };
    return true;
}

func test_zlib[] {
    mut packed: array[u8, 18] = [120, 218, 203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0, 174, 22, 11, 6];
    mut out: array[u8, 64];
    match zlib::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 30];
            test::eq_str[out[0 until (n as u64)] as str, "hello hello hello hello hello!"];
        },
        Err[e] => { test::check[false, "zlib decode"]; },
    };
}

func test_gzip[] {
    mut packed: array[u8, 30] = [31, 139, 8, 0, 0, 0, 0, 0, 2, 255,
        203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0,
        40, 251, 141, 202, 30, 0, 0, 0];
    mut out: array[u8, 64];
    match gzip::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 30];
            test::eq_str[out[0 until (n as u64)] as str, "hello hello hello hello hello!"];
        },
        Err[e] => { test::check[false, "gzip decode"]; },
    };
}

func test_gzip_optional_header[] {
    mut packed: array[u8, 73] = [31, 139, 8, 30, 0, 0, 0, 0, 0, 255, 3, 0, 120, 121, 122,
        116, 101, 115, 116, 46, 98, 105, 110, 0, 117, 110, 105, 116, 32, 116, 101, 115, 116, 0,
        28, 57, 75, 175, 202, 44, 80, 200, 47, 40, 201, 204, 207, 75, 204, 81, 200, 72, 77, 76,
        73, 45, 82, 40, 207, 47, 202, 46, 86, 4, 0, 54, 178, 168, 246, 27, 0, 0, 0];
    mut out: array[u8, 64];
    match gzip::decompress[packed[..], out[..]] {
        Ok[n] => {
            test::eq[n, 27];
            test::eq_str[out[0 until (n as u64)] as str, "gzip optional header works!"];
        },
        Err[e] => { test::check[false, "gzip optional header decode"]; },
    };
}

func test_wrapper_errors[] {
    mut z: array[u8, 18] = [120, 218, 203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0, 174, 22, 11, 6];
    mut out: array[u8, 64];
    set z[17] = z[17] ^^ 1;
    match zlib::decompress[z[..], out[..]] {
        Ok[n] => { test::check[false, "bad zlib adler accepted"]; },
        Err[e] => { test::check[e == error::CompError.BadChecksum, "zlib adler error"]; },
    };
    mut g: array[u8, 30] = [31, 139, 8, 0, 0, 0, 0, 0, 2, 255,
        203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0,
        40, 251, 141, 202, 30, 0, 0, 0];
    set g[29] = g[29] ^^ 1;
    match gzip::decompress[g[..], out[..]] {
        Ok[n] => { test::check[false, "bad gzip size accepted"]; },
        Err[e] => { test::check[e == error::CompError.BadChecksum, "gzip trailer error"]; },
    };
    mut fdict: array[u8, 6] = [120, 32, 0, 0, 0, 0];
    match zlib::decompress[fdict[..], out[..]] {
        Ok[n] => { test::check[false, "zlib preset dictionary accepted"]; },
        Err[e] => { test::check[e == error::CompError.InvalidDictionary, "zlib dictionary error"]; },
    };
    mut bad_header: array[u8, 6] = [120, 0, 0, 0, 0, 0];
    match zlib::decompress[bad_header[..], out[..]] {
        Ok[n] => { test::check[false, "bad zlib FCHECK accepted"]; },
        Err[e] => { test::check[e == error::CompError.CorruptData, "zlib FCHECK error"]; },
    };
}

func test_wrapped_encoders[] {
    expr phrase: str = "compress this response body; ";
    mut source: array[u8, 1450];
    over[i = 0 until 1450] {
        set source[i] = phrase[i % (phrase.len as i64)];
    };
    mut z: array[u8, 1600];
    mut g: array[u8, 1600];
    mut back: array[u8, 1450];
    mut table: array[i64, 4096];
    match zlib::compress[source[..], z[..], table[..]] {
        Ok[n] => {
            match zlib::decompress[z[0 until (n as u64)], back[..]] {
                Ok[m] => { test::check[same[source[..], back[..]], "zlib encoder roundtrip"]; },
                Err[e] => { test::check[false, "zlib encoded stream decode"]; },
            };
        },
        Err[e] => { test::check[false, "zlib encoder"]; },
    };
    match gzip::compress[source[..], g[..], table[..]] {
        Ok[n] => {
            match gzip::decompress[g[0 until (n as u64)], back[..]] {
                Ok[m] => { test::check[same[source[..], back[..]], "gzip encoder roundtrip"]; },
                Err[e] => { test::check[false, "gzip encoded stream decode"]; },
            };
        },
        Err[e] => { test::check[false, "gzip encoder"]; },
    };
}
