// std::text::regex: what matches, where its groups are, and that no pattern
// takes more than linear time. Expected values are Python's re and Rust's
// regex crate, which agree on all of these.
// flags: --test
// args: -q
// expect-out: test result: ok. 11 passed; 0 failed; 0 filtered out
use[std::alloc::heap];
use[std::fmt];
use[std::collections::text];
use[std::text::regex];

// "start,end" of every match of p in s, and of group g when g > 0
func spans[p: str, flags: i64, s: str, g: i64] return[str] {
    expr a = heap::default_allocator[];
    mut b  = text::builder_new[a];
    match regex::compile[p, flags] {
        Ok[re] => {
            mut m  = regex::captures_new[];
            mut at = 0;
            limit[re.search[s, at, m]] {
                if[b.count[] > 0] {
                    b.append[" "];
                };
                match fmt::format_text["{},{}", [m.start[g], m.end[g]]] {
                    Ok[t] => {
                        b.append[t];
                        text::free[t];
                    },
                    Err[e] => { return "oom"; },
                };
                set at = m.next[];
            };
            m.deinit[];
            re.deinit[];
        },
        Err[e] => { b.append["error"]; },
    };
    match b.to_owned[] {
        Ok[t] => { return t; },
        Err[e] => { return "oom"; },
    };
}

func joined[a: str, b: str] return[str] {
    match text::join[[a, b], ""] {
        Ok[t] => { return t; },
        Err[e] => { return "oom"; },
    };
}

// x, n times
func times[x: str, n: i64] return[str] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until n] {
        b.append[x];
    };
    match b.to_owned[] {
        Ok[t] => { return t; },
        Err[e] => { return "oom"; },
    };
}

func test_leftmost_then_preferred[] {
    test::eq_str[spans["a|ab", 0, "ab", 0], "0,1"];
    test::eq_str[spans["ab|a", 0, "ab", 0], "0,2"];
    test::eq_str[spans["a+", 0, "baaab", 0], "1,4"];
    test::eq_str[spans["a+?", 0, "baaab", 0], "1,2 2,3 3,4"];
    test::eq_str[spans["x*", 0, "axb", 0], "0,0 1,2 2,2 3,3"];
    test::eq_str[spans["b.*d|c", 0, "abcxd", 0], "1,5"];
}

// a match goes on past the first end, and no later attempt replaces it
func test_longer_word_after_a_match[] {
    test::eq_str[spans["[a-zA-Z]+ing", 0, "doings, singing: ing king", 0], "0,5 8,15 21,25"];
}

// fewer rounds first: (.+?){1,3}? tries one long round before two short ones
func test_lazy_counts[] {
    test::eq_str[spans["(.+?){1,3}?(\\w[a-c]{1,3})", 0, "nagb", 1], "1,2"];
    test::eq_str[spans["a{2}", 0, "aaaaa", 0], "0,2 2,4"];
    test::eq_str[spans["a{2,}", 0, "aaaaa", 0], "0,5"];
    test::eq_str[spans["a{1,3}", 0, "aaaaa", 0], "0,3 3,5"];
    test::eq_str[spans["a{1,3}?", 0, "aaa", 0], "0,1 1,2 2,3"];
}

// the literal a pattern must hold is looked for 16 and 8 bytes at a time: at
// every place from the start and before the end, after near misses
func test_literal_at_every_place[] {
    mut lead = "";
    over[i = 0 until 40] {
        set lead = joined[lead, "."];
        mut tail = "";
        over[k = 0 until 20] {
            set tail = joined[tail, "i"];
            expr s = joined[joined[lead, "xing"], tail];
            match fmt::format_text["{},{}", [i + 1, i + 5]] {
                Ok[want] => { test::eq_str[spans["[a-z]ing", 0, s, 0], want]; },
                Err[_] => { test::check[false, "oom"]; },
            };
        };
        test::eq_str[spans["[a-z]ing", 0, joined[lead, "xin.ig"], 0], ""];
    };
}

func test_groups[] {
    expr s = "key = value; k2=v2;";
    test::eq_str[spans["(\\w+)\\s*=\\s*(\\w+);", 0, s, 1], "0,3 13,15"];
    test::eq_str[spans["(\\w+)\\s*=\\s*(\\w+);", 0, s, 2], "6,11 16,18"];
    test::eq_str[spans["(a)|(b)", 0, "ba", 1], "-1,-1 1,2"];
    test::eq_str[spans["(?:a(b))+", 0, "abab", 1], "3,4"];
}

func test_assertions[] {
    test::eq_str[spans["^a", 0, "a\na", 0], "0,1"];
    test::eq_str[spans["^a", regex::MULTILINE, "a\na", 0], "0,1 2,3"];
    test::eq_str[spans["a$", 0, "a\na", 0], "2,3"];
    test::eq_str[spans["a$", regex::MULTILINE, "a\na", 0], "0,1 2,3"];
    test::eq_str[spans["^$", regex::MULTILINE, "a\n\nb", 0], "2,2"];
    test::eq_str[spans["\\bab\\b", 0, "ab cab ab_ ab", 0], "0,2 11,13"];
    test::eq_str[spans["\\Bb", 0, "b ab", 0], "3,4"];
    test::eq_str[spans["a.b", 0, "a\nb", 0], ""];
    test::eq_str[spans["a.b", regex::DOTALL, "a\nb", 0], "0,3"];
}

// a literal every match holds lets the search skip; starts must not move
func test_required_literal[] {
    expr far = times["no match here. ", 100];
    test::eq_str[spans["\\w*cabin\\w*", 0, joined[far, "the cabinet, a cabin"], 0], "1504,1511 1515,1520"];
    test::eq_str[spans["(x+)yz", 0, "yz xyz yz xxyz", 1], "3,4 10,12"];
    test::eq_str[spans["a.*zing|bing", 0, "a bing zing", 0], "0,11"];
    test::eq_str[spans["abcabcabcabd", 0, "abcabcabcabcabcabd", 0], "6,18"];
    test::eq_str[spans["needle", 0, far, 0], ""];
}

func test_whole_text[] {
    match regex::compile["a|ab|(a)(b)c", 0] {
        Ok[re] => {
            mut m = regex::captures_new[];
            test::check[re.full["ab", m], "regex"];
            test::check[re.full["abc", m], "regex"];
            test::eq_str[re.group["abc", m, 2], "b"];
            test::check[!re.full["abcd", m], "regex"];
            test::check[!re.full["", m], "regex"];
            m.deinit[];
            re.deinit[];
        },
        Err[e] => { test::check[false, "regex"]; },
    };
}

// a backtracking matcher takes 2^n steps (or gives up) on these
func test_linear_time[] {
    expr s = times["a", 5000];
    test::eq_str[spans["(a+)+b", 0, s, 0], ""];
    test::eq_str[spans["(a*)*$", 0, s, 0], "0,5000 5000,5000"];
    test::eq_str[spans["(a|aa)+$", 0, s, 0], "0,5000"];
    test::eq_str[spans["(.*)(.*)(.*)x", 0, s, 0], ""];
}

// this pattern has 2^12 states, more than the table keeps: it starts over
func test_more_states_than_the_table_holds[] {
    mut b = text::builder_new[heap::default_allocator[]];
    mut x = 12345;
    over[i = 0 until 20000] {
        set x = (x * 1103515245 + 12345) % 2147483648;
        if[((x >> 16) & 1) == 1] {
            b.append["a"];
        } else {
            b.append["b"];
        };
    };
    b.append["c"];
    match b.to_owned[] {
        Ok[s] => {
            // the a exactly 12 before the c
            expr got = spans["a[ab]{12}c|b[ab]{12}c", 0, s, 0];
            test::eq_str[got, "19987,20001"];
        },
        Err[e] => { test::check[false, "regex"]; },
    };
}

func test_bad_patterns[] {
    test::eq_str[spans["(a", 0, "a", 0], "error"];
    test::eq_str[spans["a)", 0, "a", 0], "error"];
    test::eq_str[spans["[a", 0, "a", 0], "error"];
    test::eq_str[spans["((a{1000}){1000}){1000}", 0, "a", 0], "error"];
}
