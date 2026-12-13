// std::core::strings through std::test (external tests: the exports only).
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::core::strings];

expr TRIM_IN: array[str, 5] = ["", "  a", "b  ", "\t c d \n", "e"];
expr TRIM_OUT: array[str, 5] = ["", "a", "b", "c d", "e"];

func trim_case[i: i64] {
    test::eq_str[strings::trim[TRIM_IN[i]], TRIM_OUT[i]];
}

func test_trim[] {
    test::table["cases", 5, trim_case];
}

func test_prefix_suffix[] {
    test::check[strings::starts_with["sigma", "sig"], "starts_with"];
    test::check[!strings::starts_with["si", "sig"], "short starts_with"];
    test::check[strings::ends_with["sigma", "ma"], "ends_with"];
    test::check[strings::starts_with["x", ""], "empty prefix"];
}

func test_find[] {
    test::eq[strings::find["hello world", "o w"], 4];
    test::eq[strings::find["hello", "z"], 0 - 1];
    test::eq[strings::find_byte["abc", 99 as u8], 2];
    test::eq[strings::count_byte["banana", 97 as u8], 3];
    test::check[strings::contains["abc", "bc"], "contains"];
}

func test_compare[] {
    test::check[strings::equal["a", "a"], "equal"];
    test::check[!strings::equal["a", "ab"], "unequal lengths"];
    test::check[strings::equal_fold["SiGmA", "sigma"], "equal_fold"];
    test::check[strings::compare["a", "b"] < 0, "a < b"];
    test::check[strings::compare["b", "a"] > 0, "b > a"];
    test::eq[strings::compare["ab", "ab"], 0];
}

expr NUM_IN: array[str, 4] = ["0", "42", "-17", "9223372036854775807"];
expr NUM_OUT: array[i64, 4] = [0, 42, 0 - 17, 9223372036854775807];

func parse_case[i: i64] {
    match strings::parse_i64[NUM_IN[i]] {
        Ok[v] => { test::eq[v, NUM_OUT[i]]; },
        Err[e] => { test::fail["parse_i64 rejected a number"]; },
    };
}

func test_parse_i64[] {
    test::table["ok", 4, parse_case];
    match strings::parse_i64["12x"] {
        Ok[v] => { test::fail["parse_i64 accepted 12x"]; },
        Err[e] => { },
    };
}

func test_chars[] {
    test::check[strings::is_digit[55 as u8], "is_digit"];
    test::check[strings::is_space[32 as u8], "is_space"];
    test::eq[strings::to_upper[97 as u8] as i64, 65];
    test::eq[strings::to_lower[90 as u8] as i64, 122];
}
