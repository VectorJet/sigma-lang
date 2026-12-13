// term::clipboard: OSC 52 base64 encoding into caller-owned storage.
// flags: --test
// args: -q
use[term::clipboard];

func test_encode[] {
    @unsafe {
        mut out: array[u8, 4096];
    mut dst: mut slice[u8] = out[..];
    expr n = clipboard::encode_text_into["hello", dst];
    test::eq_str[view[addr[out[0]] as ptr[u8], n] as str, "aGVsbG8="];
    expr m = clipboard::encode_text_into["Sigma 👍", dst];
    test::eq_str[view[addr[out[0]] as ptr[u8], m] as str, "U2lnbWEg8J+RjQ=="];
    expr k = clipboard::encode_text_into["\x00\x01\x02", dst];
    test::eq_str[view[addr[out[0]] as ptr[u8], k] as str, "AAEC"];
    mut large: array[u8, 3001];
        test::eq[clipboard::encode_text_into[view[addr[large[0]] as ptr[u8], 3001] as str, dst], 0 - 1];
    }
}

func test_decode_response[] {
    @unsafe {
        mut out: array[u8, 64];
        mut dst: mut slice[u8] = out[..];
        expr a = clipboard::decode_response["\x1b]52;c;aGVsbG8=\x07", dst];
        test::eq_str[view[addr[out[0]] as ptr[u8], a] as str, "hello"];
        expr b = clipboard::decode_response["\x1b]52;p;U2lnbWE=\x1b\\", dst];
        test::eq_str[view[addr[out[0]] as ptr[u8], b] as str, "Sigma"];
        expr c = clipboard::decode_response["\x1b]52;c;AAEC\xc2\x9c", dst];
        test::eq[c, 3];
        test::eq[clipboard::decode_response["\x1b]52;c;bad?\x07", dst], 0 - 1];
    }
}
