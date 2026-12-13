// libsig core: slices and strings.
// expect-out: ok
use[std::io];
use[is_empty from std::core::slices];
use[len from std::core::slices];
use[std::core::slices];
use[index_of from std::core::slices];
use[last_index_of from std::core::slices];
use[contains from std::core::slices];
use[count from std::core::slices];
use[equal from std::core::slices];
use[flip from std::core::slices];
use[fill from std::core::slices];
use[copy from std::core::slices];
use[find from std::core::slices];
use[starts_with from std::core::slices];
use[ends_with from std::core::slices];
use[std::core::strings];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

func main[] {
    // ---- slices ----
    mut xs: array[i64, 6] = [4, 8, 15, 16, 8, 42];
    expr v: slice[i64] = xs[..];
    check[index_of[i64][v, 8] == 1 && last_index_of[i64][v, 8] == 4 && index_of[i64][v, 99] == 0 - 1, "index_of"];
    check[contains[i64][v, 42] && !contains[i64][v, 43] && count[i64][v, 8] == 2, "contains/count"];
    check[slices::sum[v] == 93 && slices::min_of[v] == 4 && slices::max_of[v] == 42, "folds"];
    check[starts_with[i64][v, v[0 until 2]] && ends_with[i64][v, v[4 until 6]] && !starts_with[i64][v, v[1 until 3]], "prefix/suffix"];
    check[find[i64][v, v[2 until 4]] == 2 && find[i64][v, v[0 until 0]] == 0, "find"];
    mut ys: array[i64, 6];
    mut w: mut slice[i64] = ys[..];
    check[copy[i64][w, v] == 6 && equal[i64][w, v], "copy/equal"];
    flip[i64][w];
    check[ys[0] == 42 && ys[5] == 4 && !equal[i64][w, v], "flip"];
    fill[i64][w, 7];
    check[slices::sum[w] == 42, "fill"];
    check[copy[i64][w[0 until 2], v] == 2, "copy short dst"];
    check[is_empty[i64][v[0 until 0]] && len[i64][v] == 6, "len"];

    // ---- byte classes ----
    check[strings::is_space[32] && strings::is_space[10] && !strings::is_space[65], "space"];
    check[strings::is_digit[48] && strings::is_digit[57] && !strings::is_digit[58], "digit"];
    check[strings::is_alpha[90] && strings::is_alnum[48] && !strings::is_alnum[45], "alpha"];
    check[strings::to_upper[97] == 65 && strings::to_lower[65] == 97 && strings::to_upper[49] == 49, "case"];

    // ---- str ----
    check[strings::equal["abc", "abc"] && !strings::equal["abc", "abd"] && !strings::equal["abc", "ab"], "equal"];
    check[strings::equal_fold["HeLLo", "hello"] && !strings::equal_fold["a", "b"], "fold"];
    check[strings::compare["a", "b"] < 0 && strings::compare["b", "a"] > 0 && strings::compare["ab", "a"] > 0 && strings::compare["x", "x"] == 0, "compare"];
    check[strings::starts_with["hello world", "hello"] && strings::ends_with["hello world", "world"] && !strings::ends_with["hi", "hello"], "affix"];
    check[strings::find["hello world", "o w"] == 4 && strings::find["abc", "z"] == 0 - 1 && strings::find["abc", ""] == 0 && strings::contains["abcabc", "ca"], "find str"];
    check[strings::find_byte["a.b.c", 46] == 1 && strings::rfind_byte["a.b.c", 46] == 3 && strings::count_byte["a.b.c", 46] == 2 && strings::find_byte["abc", 46] == 0 - 1, "bytes in str"];
    check[strings::equal[strings::trim["  \t hi there \n"], "hi there"], "trim"];
    check[strings::trim["   "].len == 0 && strings::trim[""].len == 0, "trim empty"];
    check[strings::hash["a"] != strings::hash["b"] && strings::hash["abc"] == strings::hash["abc"], "hash"];
    // FNV-1a 64 reference vector: hash("a") = 0xaf63dc4c8601ec8c
    check[strings::hash["a"] == (((0xaf63dc4c as u64) << 32) | (0x8601ec8c as u64)), "fnv a"];
    check[strings::hash[""] == (((0xcbf29ce4 as u64) << 32) | (0x84222325 as u64)), "fnv offset"];

    // ---- numbers ----
    match strings::parse_i64["12345"] { Ok[n] => { check[n == 12345, "parse"]; }, Err[e] => { check[false, "parse err"]; }, };
    match strings::parse_i64["-42"] { Ok[n] => { check[n == 0 - 42, "neg"]; }, Err[e] => { check[false, "neg err"]; }, };
    match strings::parse_i64["+7"] { Ok[n] => { check[n == 7, "plus"]; }, Err[e] => { check[false, "plus err"]; }, };
    match strings::parse_i64["-0"] { Ok[n] => { check[n == 0, "neg zero"]; }, Err[e] => { check[false, "negzero err"]; }, };
    match strings::parse_i64["9223372036854775807"] { Ok[n] => { check[n == 9223372036854775807, "max"]; }, Err[e] => { check[false, "max err"]; }, };
    match strings::parse_i64["-9223372036854775808"] { Ok[n] => { check[n < 0 && n + 1 == 0 - 9223372036854775807, "min"]; }, Err[e] => { check[false, "min err"]; }, };
    match strings::parse_i64["9223372036854775808"] { Ok[n] => { check[false, "over ok"]; }, Err[e] => {}, };
    match strings::parse_i64["-9223372036854775809"] { Ok[n] => { check[false, "under ok"]; }, Err[e] => {}, };
    match strings::parse_i64[""] { Ok[n] => { check[false, "empty ok"]; }, Err[e] => {}, };
    match strings::parse_i64["-"] { Ok[n] => { check[false, "sign ok"]; }, Err[e] => {}, };
    match strings::parse_i64["12a"] { Ok[n] => { check[false, "junk ok"]; }, Err[e] => {}, };

    mut buf: array[u8, 24];
    mut out: mut slice[u8] = buf[..];
    expr n1 = strings::write_i64[out, 0 - 907];
    check[n1 == 4 && buf[0] == 45 && buf[1] == 57 && buf[3] == 55, "write neg"];
    expr n2 = strings::write_i64[out, 0];
    check[n2 == 1 && buf[0] == 48, "write zero"];
    expr n3 = strings::write_i64[out, 9223372036854775807];
    check[n3 == 19 && buf[0] == 57 && buf[18] == 55, "write max"];
    check[strings::write_i64[out[0 until 2], 123] == 0 - 1, "write too small"];
    io::out["ok\n"];
}
