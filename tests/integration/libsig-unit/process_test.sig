// std::process::cmd through std::test: spawn, exit codes, PATH search,
// redirects, start failures reported by the parent, rendering.
// flags: --test
// args: -q
// expect-out: test result: ok. 11 passed; 0 failed; 0 filtered out
use[std::process::cmd];
use[std::process::proc];
use[std::process::chain];
use[std::fs::file];
use[std::collections::text];
use[std::platform::syscall::calls];

// per-process temp names: the target lanes run this file at the same time
mut G_pid: array[u8, 24];
mut G_pidlen: i64 = 0;

func tmp[name: str] return[str] {
    if[G_pidlen == 0] {
        mut p: i64 = 0;
        @unsafe { set p = calls::sys_getpid[]; };
        mut d: array[u8, 24];
        mut n: i64 = 0;
        limit[p > 0] {
            set d[n] = (48 + p % 10) as u8;
            set p = p / 10;
            set n += 1;
        };
        over[i = 0 until n] {
            set G_pid[i] = d[n - 1 - i as i64];
        };
        set G_pidlen = n;
    };
    @unsafe {
        expr pid = view[bitcast[addr[G_pid[0]], ptr[u8]], G_pidlen] as str;
        match text::concat["/tmp/sigma_proc_", pid] {
            Ok[a] => {
                match text::concat[a, name] {
                    Ok[b] => { return b; },
                    Err[e] => { },
                };
            },
            Err[e] => { },
        };
    };
    return "/tmp/sigma_proc_oom";
}

func ok[r: i64!cmd::ProcError, what: str] {
    match r {
        Ok[x] => { },
        Err[e] => { test::check[false, what]; test::eq_str[cmd::describe[e], "Ok"]; },
    };
}

func test_exit_codes[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["true"];
    ok[c.run[], "true runs"];
    test::eq[c.count[], 0];
    c.arg["sh"];  c.arg["-c"];  c.arg["exit 3"];
    match c.status[] {
        Ok[code] => { test::eq[code, 3]; test::eq[c.exit_code[], 3]; },
        Err[e] => { test::check[false, "status"]; },
    };
    c.arg["false"];
    match c.run[] {
        Ok[x] => { test::check[false, "false must fail"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Failed"]; },
    };
}

func test_not_found[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["no-such-program-sigma-xyz"];
    match c.status[] {
        Ok[x] => { test::check[false, "must not start"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "NotFound"]; },
    };
    c.arg["/no/such/abs"];
    match c.status[] {
        Ok[x] => { test::check[false, "must not start"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "NotFound"]; },
    };
    match c.status[] {
        Ok[x] => { test::check[false, "empty"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Empty"]; },
    };
}

func test_redirects[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["sh"];  c.arg["-c"];  c.arg["echo out; echo err >&2"];
    c.stdout[tmp["_out.txt"]];
    c.stderr[tmp["_err.txt"]];
    ok[c.run[], "run"];
    match file::load[tmp["_out.txt"]] {
        Ok[s] => { test::eq_str[s, "out\n"]; text::free[s]; },
        Err[e] => { test::check[false, "load out"]; },
    };
    match file::load[tmp["_err.txt"]] {
        Ok[s] => { test::eq_str[s, "err\n"]; text::free[s]; },
        Err[e] => { test::check[false, "load err"]; },
    };
    c.arg["tr"];  c.arg["a-z"];  c.arg["A-Z"];
    c.stdin[tmp["_out.txt"]];
    c.stdout[tmp["_up.txt"]];
    ok[c.run[], "tr"];
    match file::load[tmp["_up.txt"]] {
        Ok[s] => { test::eq_str[s, "OUT\n"]; text::free[s]; },
        Err[e] => { test::check[false, "load up"]; },
    };
    c.arg["true"];
    c.stdin["/no/such/input"];
    match c.run[] {
        Ok[x] => { test::check[false, "open must fail"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "OpenFailed"]; },
    };
}

func test_spawn_wait[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["sh"];  c.arg["-c"];  c.arg["exit 0"];
    expr a = c.spawn[];

    c.reset[];
    c.arg["sh"];  c.arg["-c"];  c.arg["exit 5"];
    expr b = c.spawn[];
    match a { Ok[p] => { ok[cmd::wait[p], "wait a"]; }, Err[e] => { }, };
    match b { Ok[p] => { match cmd::wait_code[p] { Ok[k] => { test::eq[k, 5]; }, Err[e] => { test::check[false, "wait b"]; }, }; }, Err[e] => { }, };
    c.reset[];
    c.arg["sh"];  c.arg["-c"];  c.arg["kill -9 $$"];
    match c.status[] {
        Ok[x] => { test::check[false, "signal"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Signaled"]; },
    };
}

func test_render[] {
    mut c = cmd::new[];
    c.arg["cc"];  c.arg["-o"];  c.arg["main"];  c.arg["a b.c"];  c.arg["it's"];  c.arg[""];
    match c.render[] {
        Ok[s] => { test::eq_str[s, "cc -o main 'a b.c' 'it'\\''s' ''"]; text::free[s]; },
        Err[e] => { test::check[false, "render"]; },
    };
}

func test_extend[] {
    cmd::set_echo[false];
    mut prefix = cmd::new[];
    prefix.arg["sh"];  prefix.arg["-c"];
    mut c = cmd::new[];
    c.extend[prefix];
    expr xs: array[str, 1] = ["exit 7"];
    c.args_from[xs];
    test::eq[c.count[], 3];
    match c.status[] { Ok[k] => { test::eq[k, 7]; }, Err[e] => { test::check[false, "ext"]; }, };
}

func test_procs[] {
    cmd::set_echo[false];
    test::check[proc::nprocs[] >= 1, "nprocs"];
    mut ps = proc::procs_new[2];
    mut c = cmd::new[];
    over[i = 0 until 5] {
        c.arg["sh"];  c.arg["-c"];  c.arg["sleep 0.05"];
        ok[ps.run[c], "pool run"];
        test::check[ps.count[] <= 2, "pool limit"];
    };
    ok[ps.wait_all[], "wait_all"];
    test::eq[ps.count[], 0];
    c.arg["true"];  ok[ps.run[c], "t"];
    c.arg["false"]; ok[ps.run[c], "f"];
    c.arg["true"];  ok[ps.run[c], "t2"];
    match ps.wait_all[] {
        Ok[x] => { test::check[false, "one failed"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Failed"]; },
    };
    ok[ps.wait_all[], "failure count resets"];
}

func test_chain[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    mut ch = chain::begin[];
    c.arg["printf"];  c.arg["b\\na\\nb\\nc\\n"];  ok[ch.cmd[c], "s1"];
    c.arg["sort"];                                 ok[ch.cmd[c], "s2"];
    c.arg["uniq"];                                 ok[ch.cmd[c], "s3"];
    c.arg["tr"];  c.arg["a-z"];  c.arg["A-Z"];     ok[ch.cmd[c], "s4"];
    ok[ch.end_to[tmp["_chain.txt"]], "end"];
    match file::load[tmp["_chain.txt"]] {
        Ok[s] => { test::eq_str[s, "A\nB\nC\n"]; text::free[s]; },
        Err[e] => { test::check[false, "load"]; },
    };
    mut ch2 = chain::begin_from[tmp["_chain.txt"]];
    c.arg["grep"];  c.arg["B"];   ok[ch2.cmd[c], "g"];
    c.arg["false"];               ok[ch2.cmd[c], "f"];
    match ch2.end[] {
        Ok[x] => { test::check[false, "pipefail"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Failed"]; },
    };
}

func test_chain_start_error[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    mut ch = chain::begin[];
    c.arg["true"];                    ok[ch.cmd[c], "s1"];
    c.arg["no-such-prog-sigma"];      ok[ch.cmd[c], "s2 deferred"];
    match ch.end[] {
        Ok[x] => { test::check[false, "start error"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "NotFound"]; },
    };
}

// remove this run's temp files (std::test calls it after the last test)
func test_teardown[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["sh"];  c.arg["-c"];  c.arg["rm -f \"$0\"_*"];  c.arg[tmp[""]];
    c.run[];
}

func test_output[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["sh"];  c.arg["-c"];  c.arg["echo hello; echo err >&2"];  c.stderr["/dev/null"];
    match c.output[] {
        Ok[s] => { test::eq_str[s, "hello\n"]; text::free[s]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Ok"]; },
    };
    test::eq[c.exit_code[], 0];
    test::eq[c.count[], 0];
    // more than one pipe buffer (64 KiB)
    c.arg["sh"];  c.arg["-c"];  c.arg["head -c 200000 /dev/zero | tr '\\0' x"];
    match c.output[] {
        Ok[s] => { test::eq[s.len as i64, 200000]; text::free[s]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Ok"]; },
    };
    c.arg["true"];
    match c.output[] {
        Ok[s] => { test::eq[s.len as i64, 0]; text::free[s]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Ok"]; },
    };
    c.arg["sh"];  c.arg["-c"];  c.arg["echo partial; exit 4"];
    match c.output[] {
        Ok[s] => { test::check[false, "exit 4 must fail"]; text::free[s]; },
        Err[e] => { test::eq_str[cmd::describe[e], "Failed"]; },
    };
    test::eq[c.exit_code[], 4];
    c.arg["no-such-prog-sigma"];
    match c.output[] {
        Ok[s] => { test::check[false, "not found"]; text::free[s]; },
        Err[e] => { test::eq_str[cmd::describe[e], "NotFound"]; },
    };
}

func test_cwd[] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.arg["pwd"];
    c.cwd["/"];
    match c.output[] {
        Ok[s] => { test::eq_str[s, "/\n"]; },
        Err[e] => { test::check[false, "pwd in /"]; },
    };
    c.arg["pwd"];
    c.cwd["/no/such/dir/sigma"];
    match c.status[] {
        Ok[x] => { test::check[false, "a missing cwd must not start"]; },
        Err[e] => { test::eq_str[cmd::describe[e], "NotFound"]; },
    };
}
