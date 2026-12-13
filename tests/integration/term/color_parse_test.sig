// term::color::parse: named ANSI colors and short/full hex syntax.
// flags: --test
// args: -q
use[term::color];

func test_hex_colors[] {
    match color::parse["#ff8800"] {
        Ok[c] => { test::eq[c.kind, color::KIND_RGB]; test::eq[c.value, 0xFF8800]; },
        Err[e] => { test::check[false, "full hex color parses"]; },
    };
    match color::parse["#f08"] {
        Ok[c] => { test::eq[c.value, 0xFF0088]; },
        Err[e] => { test::check[false, "short hex color parses"]; },
    };
}

func test_named_colors[] {
    match color::parse["Bright Blue"] {
        Ok[c] => { test::eq[c.kind, color::KIND_BASIC]; test::eq[c.value, color::BRIGHT + color::BLUE]; },
        Err[e] => { test::check[false, "bright named color parses"]; },
    };
    match color::parse["purple"] {
        Ok[c] => { test::eq[c.value, color::MAGENTA]; },
        Err[e] => { test::check[false, "purple alias parses"]; },
    };
    match color::parse["not-a-color"] {
        Ok[c] => { test::check[false, "invalid name rejected"]; },
        Err[e] => { test::check[true, "invalid name rejected"]; },
    };
}
