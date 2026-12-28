// std::encoding::document: text of its own put in once more, which moves while it
// grows: an INI value that goes on over many lines, and push_again.
// flags: --test
// timeout: 180
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[std::alloc::page];
use[std::collections::text];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::ini];

func test_ini_long_value[] {
    mut src = text::builder_new[heap::default_allocator[]];
    defer src.release[];
    src.append["[a]\nkey = 0"];
    over[i = 0 until 3000] { src.append["\n  the value goes on here"]; };
    src.append["\n"];
    // pages are given back at once: a stale view faults
    mut d = document::document_new[page::page_allocator[]];
    defer d.deinit[];
    match ini::parse[d, src.as_str[]] {
        Ok[root] => { test::eq[d.text_of[d.path[root, "a.key"]].len as i64, 1 + 3000 * 23]; },
        Err[e] => { test::check[false, "a long value"]; },
    };
}

func test_push_again[] {
    mut d = document::document_new[page::page_allocator[]];
    defer d.deinit[];
    match d.push_str["0123456789"] { Ok[at] => {}, Err[e] => {}, };
    mut ok = true;
    over[i = 0 until 18] {
        match d.push_again[0, d.mark[]] { Ok[at] => {}, Err[e] => { set ok = false; }, };
    };
    test::check[ok && d.mark[] == 2621440, "doubled 18 times"];
    match d.add_text[document::STRING, d.mark[] - 10] {
        Ok[n] => { test::check[d.text_of[n] == "0123456789", "the last ten bytes"]; },
        Err[e] => { test::check[false, "a node"]; },
    };
}
