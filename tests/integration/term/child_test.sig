/*
 * std::process::child: piped streams, input larger than a pipe holds, a
 * deadline that ends a command and what it started, and reading as output
 * arrives.
 */
use[std::core::strings];
use[std::process::child];
use[std::process::cmd];
use[std::collections::text];
use[std::alloc::heap];

func shell[script: str] return[cmd::Cmd] {
    mut c = cmd::new[];
    c.arg["/bin/sh"];
    c.arg["-c"];
    c.arg[script];
    return c;
}

@test["streams and the exit code come back"] {
    match child::start[shell["cat; echo oops >&2; exit 3"]] {
        Ok[made] => {
            mut ch = made;
            expr p = addr[ch];
            p.communicate["hello\n", 5000];
            test::check[strings::equal[p.out[], "hello\n"], "stdout"];
            test::check[strings::equal[p.err[], "oops\n"], "stderr"];
            test::eq[p.code[], 3];
            test::check[!p.timed_out[], "in time"];
            p.close[];
        },
        Err[e] => { test::fail["did not start"]; },
    };
}

@test["input and output larger than the pipes do not deadlock"] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until 40000] {
        match b.append["0123456789012345678\n"] {
            Ok[n] => {},
            Err[e] => { test::fail["out of memory"]; },
        };
    };
    match child::start[shell["cat"]] {
        Ok[made] => {
            mut ch = made;
            expr p = addr[ch];
            p.communicate[b.as_str[], 20000];
            test::eq[p.out[].len as i64, 800000];
            test::eq[p.code[], 0];
            p.close[];
        },
        Err[e] => { test::fail["did not start"]; },
    };
    b.release[];
}

@test["a deadline kills the command and what it started"] {
    match child::start[shell["echo begun; sleep 30 & sleep 30"]] {
        Ok[made] => {
            mut ch = made;
            expr p = addr[ch];
            p.communicate["", 300];
            test::check[p.timed_out[], "timed out"];
            test::eq[p.code[], 128 + 9];
            test::check[strings::equal[p.out[], "begun\n"], "what it printed first"];
            p.close[];
        },
        Err[e] => { test::fail["did not start"]; },
    };
}

@test["output is read as it arrives"] {
    match child::start[shell["read x; echo got $x; read y; echo then $y"]] {
        Ok[made] => {
            mut ch = made;
            expr p = addr[ch];
            test::check[p.send["one\n"], "send"];
            limit[p.out[].len == 0 && p.pump[5000]] {};
            test::check[strings::equal[p.out[], "got one\n"], "first answer"];
            test::check[p.running[], "still running"];
            p.clear[];
            p.send["two\n"];
            p.close_input[];
            test::check[p.finish[5000], "ended"];
            test::check[strings::equal[p.out[], "then two\n"], "second answer"];
            p.close[];
        },
        Err[e] => { test::fail["did not start"]; },
    };
}
