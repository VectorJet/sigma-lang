// compiler/core/bigint text conversion (the bc engine, book 21.1): the
// divide-and-conquer decimal printer and reader against Python's digits
// (length and FNV-1a hash), and decimal / hex round trips, on every
// target. The 95k-digit cases are bigint_big_test.sig (host only).
// timeout: 180
// flags: --test -L sigma/compiler/core
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[sigma::compiler::core::bigint];

// bi_text / bi_hex return a cstr; the checks read its bytes by address
func text_addr[t: cstr] return[i64] {
    @unsafe {
        return bitcast[t, i64];
    };
}

func text_len[t: i64] return[i64] {
    @unsafe {
        mut n: i64 = 0;
        limit[deref[bitcast[t + n, rawptr], u8] != 0][n = n + 1] {
        };
        return n;
    };
}

func fnv[t: i64, n: i64] return[u64] {
    @unsafe {
        mut h: u64 = 1469598103934665603;
        over[i = 0 until n] {
            set h = (h ^^ (deref[bitcast[t + i as i64, rawptr], u8] as u64)) *% 1099511628211;
        };
        return h;
    };
}

func check_text[v: i64, len: i64, hash: u64] {
    expr t = text_addr[bigint::bi_text[v]];
    expr n = text_len[t];
    test::eq[n, len];
    test::check[fnv[t, n] == hash, "digits"];
    // read back: decimal (sign aside) and hex
    expr m = bigint::bi_with_sign[bigint::bi_add[v, bigint::bi_from[0]], 0];
    expr mt = text_addr[bigint::bi_text[m]];
    test::eq[bigint::bi_cmp[bigint::bi_parse[mt, text_len[mt]], m], 0];
    expr hx = bigint::bi_hex[m];
    test::eq[bigint::bi_cmp[bigint::bi_parse[hx, text_len[hx]], m], 0];
}

func test_big_text[] {
    // ~1000 limbs: several divide-and-conquer levels on every target
    check_text[bigint::bi_pow[bigint::bi_from[3], 40000], 19085, 2589814597479317774];
    // long runs of zeros and nines in the padded low parts
    check_text[bigint::bi_pow[bigint::bi_from[10], 5000], 5001, 15347926036947905078];
    check_text[bigint::bi_sub[bigint::bi_pow[bigint::bi_from[10], 7000], bigint::bi_from[1]], 7000, 11582908635380535307];
}

func test_small_text[] {
    check_text[bigint::bi_from[0 - 12345], 6, 11090222902340743233];
}
