// std::uuid: v4/v7 layout, text round trip, parse errors.
// flags: --test
// args: -q
// expect-out: test result: ok. 3 passed; 0 failed; 0 filtered out
use[std::uuid];

func text_of[u: uuid::Uuid, buf: mut slice[u8]] return[str] {
    uuid::format[u, buf];
    return buf[0 until 36] as str;
}

func test_versions[] {
    mut buf: array[u8, 36];
    match uuid::v4[] {
        Ok[u] => {
            test::eq[uuid::version[u], 4];
            test::eq[(u.bytes[8] >> 6) as i64, 2];
        },
        Err[e] => { test::check[false, "v4"]; },
    };
    match uuid::v7_at[1764149400123] {
        Ok[u] => {
            test::eq[uuid::version[u], 7];
            test::eq[uuid::v7_ms[u], 1764149400123];
            expr s = text_of[u, buf[..]];
            test::check[s[0 until 13] as str == "019abf7f-923b", s];
        },
        Err[e] => { test::check[false, "v7"]; },
    };
}

func test_order[] {
    mut a = uuid::nil[];
    mut b = uuid::nil[];
    match uuid::v7_at[1000] { Ok[u] => { set a = u; }, Err[e] => {}, };
    match uuid::v7_at[1001] { Ok[u] => { set b = u; }, Err[e] => {}, };
    test::check[a.bytes[5] < b.bytes[5], "later sorts after"];
    test::check[!uuid::equal[a, b], "distinct"];
}

func test_text[] {
    mut buf: array[u8, 36];
    match uuid::parse["F81D4FAE-7DEC-11D0-A765-00A0C91E6BF6"] {
        Ok[u] => {
            test::check[text_of[u, buf[..]] == "f81d4fae-7dec-11d0-a765-00a0c91e6bf6", "round trip"];
            test::eq[uuid::version[u], 1];
        },
        Err[e] => { test::check[false, "parse"]; },
    };
    test::check[text_of[uuid::nil[], buf[..]] == uuid::NIL_TEXT, "nil"];
    match uuid::parse["f81d4fae7dec-11d0-a765-00a0c91e6bf6x"] { Ok[u] => { test::check[false, "dash"]; }, Err[e] => {}, };
    match uuid::parse["g81d4fae-7dec-11d0-a765-00a0c91e6bf6"] { Ok[u] => { test::check[false, "hex"]; }, Err[e] => {}, };
    match uuid::parse["short"] { Ok[u] => { test::check[false, "len"]; }, Err[e] => {}, };
}
