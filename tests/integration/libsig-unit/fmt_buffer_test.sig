// Formatting into memory, where digits and literals are made in place, says
// what formatting through a plain writer says (no such short cut), at every
// size around the word the scans go by.
// flags: --test
// args: -q
// expect-out: test result: ok. 5 passed; 0 failed; 0 filtered out
use[std::alloc::heap];
use[std::collections::text];
use[std::core::strings];
use[std::fmt];
use[std::fmt::debug];
use[std::fmt::format];
use[std::io::writer];

// both ways, and both equal to want
func says[pattern: str, args: slice[any], want: str] return[bool] {
    mut buf: array[u8, 256];
    mut ok = false;
    @unsafe {
        mut k = writer::sink_new[bitcast[addr[buf[0]], i64], 256];
        match format::format_to[writer::sink_writer[bitcast[addr[k], i64]], pattern, args] {
            Ok[n] => {
                set ok = n == want.len as i64 && strings::equal[view[addr[buf[0]], n] as str, want];
            },
            Err[_] => {},
        };
    };
    match fmt::format_text[pattern, args] {
        Ok[s] => {
            set ok = ok && strings::equal[s, want];
            text::free[s];
        },
        Err[_] => { return false; },
    };
    return ok;
}

func refused[pattern: str, args: slice[any]] return[bool] {
    match fmt::format_text[pattern, args] {
        Ok[s] => {
            text::free[s];
            return false;
        },
        Err[_] => { return true; },
    };
}

func test_integers[] {
    test::check[says["{}", [0], "0"], "fmt_buffer"];
    test::check[says["{} {} {}", [9, 10, 99], "9 10 99"], "fmt_buffer"];
    test::check[says["{} {} {} {}", [100, 999, 1000, 9999], "100 999 1000 9999"], "fmt_buffer"];
    test::check[says["{} {} {}", [10000, 99999, 100000], "10000 99999 100000"], "fmt_buffer"];
    test::check[says["{}|{}", [0 - 7, 0 - 12345678], "-7|-12345678"], "fmt_buffer"];
    test::check[says["{}", [9223372036854775807], "9223372036854775807"], "fmt_buffer"];
    test::check[says["{}", [0 - 9223372036854775807 - 1], "-9223372036854775808"], "fmt_buffer"];
    expr big: u64 = 18446744073709551615;
    test::check[says["{}", [big], "18446744073709551615"], "fmt_buffer"];
}

func test_literals[] {
    // a word of text whose top bit is set
    test::check[says["seven: é ünd größer {}", ["eins é zwölf größe"], "seven: é ünd größer eins é zwölf größe"], "fmt_buffer"];
    test::check[says["{:?}", ["sevenn é zwölf größe"], "\"sevenn é zwölf größe\""], "fmt_buffer"];
    // a field, a quoted brace or the end at each place of a word
    test::check[says["{}", ["x"], "x"], "fmt_buffer"];
    test::check[says["a{}b", [1], "a1b"], "fmt_buffer"];
    test::check[says["abcdefg{}abcdefg", [1], "abcdefg1abcdefg"], "fmt_buffer"];
    test::check[says["abcdefgh{}abcdefgh", [1], "abcdefgh1abcdefgh"], "fmt_buffer"];
    test::check[says["abcdefghi{}abcdefghi", [1], "abcdefghi1abcdefghi"], "fmt_buffer"];
    test::check[says["{{{}}} {{abcdefghijklmnop}}", [5], "{5} {abcdefghijklmnop}"], "fmt_buffer"];
    test::check[says["0123456789012345678901234567890", [], "0123456789012345678901234567890"], "fmt_buffer"];
}

func test_fields[] {
    test::check[says["{1}-{0}-{1:>4}", [1, 22], "22-1-  22"], "fmt_buffer"];
    test::check[says["{:08x}{}", [255, "z"], "000000ffz"], "fmt_buffer"];
    test::check[refused["{} {}", [1]], "fmt_buffer"];
    test::check[refused["abcdefghijk}", []], "fmt_buffer"];
}

func test_quoted[] {
    test::check[says["{:?}", [""], "\"\""], "fmt_buffer"];
    test::check[says["{:?}", ["plain"], "\"plain\""], "fmt_buffer"];
    test::check[says["{:?}", ["0123456789abcdef"], "\"0123456789abcdef\""], "fmt_buffer"];
    test::check[says["{:?}", ["a\"b\\c\nd"], "\"a\\\"b\\\\c\\nd\""], "fmt_buffer"];
    test::check[says["{:?}", ["01234567\t9"], "\"01234567\\t9\""], "fmt_buffer"];
    test::check[says["{:?}", ["0123456\x01"], "\"0123456\\x01\""], "fmt_buffer"];
    test::check[says["{:?}", ["tail\""], "\"tail\\\"\""], "fmt_buffer"];
    test::check[says["{:?}", ["caf\xc3\xa9 \xe2\x82\xac"], "\"caf\xc3\xa9 \xe2\x82\xac\""], "fmt_buffer"];
}

// a struct's labels, through the plain writer and into a builder that
// starts with every small amount of room left
func test_struct_labels[] {
    mut names: array[str, 3]  = ["x", "", "a_longer_field_name"];
    mut values: array[any, 3] = [7, "s", 0 - 12];
    expr want                 = "P { x: 7, : \"s\", a_longer_field_name: -12 }";
    mut buf: array[u8, 256];
    @unsafe {
        mut k   = writer::sink_new[bitcast[addr[buf[0]], i64], 256];
        expr kw = writer::sink_writer[bitcast[addr[k], i64]];
        match debug::write_struct[kw, "P", names[..], values[..]] {
            Ok[n] => {
                test::check[n == want.len as i64, "plain length"];
                test::check[strings::equal[view[addr[buf[0]], n] as str, want], "plain text"];
            },
            Err[_] => { test::check[false, "plain writer"]; },
        };
        mut pad: i64 = 0;
        limit[pad < 80][pad += 1] {
            mut b = text::builder_new[heap::default_allocator[]];
            mut i: i64 = 0;
            limit[i < pad][i += 1] { b.append["."]; };
            expr bw = writer::text_writer[addr[b]];
            match debug::write_struct[bw, "P", names[..], values[..]] {
                Ok[n] => {
                    test::check[n == want.len as i64, "builder length"];
                    test::check[strings::equal[b.as_str[][pad until pad + n], want], "builder text"];
                },
                Err[_] => { test::check[false, "builder writer"]; },
            };
            b.release[];
        };
    };
}
