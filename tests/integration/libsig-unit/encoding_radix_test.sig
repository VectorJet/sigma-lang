// std::encoding: hexadecimal and octal integers up to the largest i64. A larger
// one is an error in TOML and plain text in YAML, as in decimal.
// flags: --test
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[std::alloc::page];
use[std::encoding::document];
use[std::encoding::toml];
use[std::encoding::yaml];

func test_toml_radix[] {
    mut d = document::document_new[page::page_allocator[]];
    match toml::parse[d, "a = 0x7fffffffffffffff\nb = 0o777\n", page::page_allocator[]] {
        Ok[r] => { test::check[d.as_int[d.get[r, "a"]] == 9223372036854775807 && d.as_int[d.get[r, "b"]] == 511, "toml radix"]; },
        Err[e] => { test::check[false, "toml radix"]; },
    };
    match toml::parse[d, "a = 0x8000000000000000\n", page::page_allocator[]] {
        Ok[r] => { test::check[false, "toml: more than an i64"]; },
        Err[e] => { test::check[d.err_code == document::E_NUMBER, "toml: the code"]; },
    };
}

func test_yaml_radix[] {
    mut d = document::document_new[page::page_allocator[]];
    match yaml::parse[d, "a: 0x7fffffffffffffff\nb: 0xffffffffffffffff\nc: 0o7777777777777777777777\n", page::page_allocator[]] {
        Ok[r] => {
            test::check[d.as_int[d.get[r, "a"]] == 9223372036854775807, "yaml radix"];
            test::check[d.kind[d.get[r, "b"]] == document::STRING && d.kind[d.get[r, "c"]] == document::STRING, "yaml: more than an i64"];
        },
        Err[e] => { test::check[false, "yaml radix"]; },
    };
}
