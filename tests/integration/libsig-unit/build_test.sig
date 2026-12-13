// std::build helpers through std::test: needs_rebuild, walk (Continue /
// Skip / Stop), log levels and handlers.
// flags: --test
// args: -q
// expect-out: test result: ok. 4 passed; 0 failed; 0 filtered out
use[std::build::stale];
use[std::build::walk];
use[std::build::log];
use[std::process::cmd];
use[std::core::strings];
use[std::collections::text];
use[std::platform::syscall::calls];

// a per-process scratch directory (the target lanes run at the same time)
mut G_dir: str = "";

func dir[] return[str] {
    if[G_dir.len == 0] {
        cmd::set_echo[false];
        mut c = cmd::new[];
        c.arg["mktemp"];  c.arg["-d"];  c.arg["/tmp/sigma_build_XXXXXX"];
        match c.output[] {
            Ok[s] => { set G_dir = strings::trim[s]; },
            Err[e] => { set G_dir = "/tmp/sigma_build_fallback"; },
        };
    };
    return G_dir;
}

func p[name: str] return[str] {
    match text::concat[dir[], name] {
        Ok[s] => { return s; },
        Err[e] => { return ""; },
    };
    return "";
}

func sh[script: str] {
    mut c = cmd::new[];
    c.arg["sh"];  c.arg["-c"];  c.arg[script];  c.arg[dir[]];
    match c.run[] {
        Ok[x] => { },
        Err[e] => { test::check[false, script]; },
    };
}

func test_needs_rebuild[] {
    // $0 is the scratch dir
    sh["cd \"$0\" && touch -d '2020-01-01' old.c && touch -d '2021-01-01' out && touch -d '2022-01-01' new.c"];
    match stale::needs_rebuild1[p["/out"], p["/old.c"]] {
        Ok[b] => { test::check[!b, "older input: up to date"]; },
        Err[e] => { test::check[false, "old"]; },
    };
    expr two: array[str, 2] = [p["/old.c"], p["/new.c"]];
    match stale::needs_rebuild[p["/out"], two] {
        Ok[b] => { test::check[b, "newer input: rebuild"]; },
        Err[e] => { test::check[false, "new"]; },
    };
    match stale::needs_rebuild1[p["/missing_out"], p["/old.c"]] {
        Ok[b] => { test::check[b, "missing output: rebuild"]; },
        Err[e] => { test::check[false, "missing out"]; },
    };
    match stale::needs_rebuild1[p["/out"], p["/missing.c"]] {
        Ok[b] => { test::check[false, "missing input must be an error"]; },
        Err[e] => { },
    };
}

mut G_seen: i64 = 0;
mut G_dirs: i64 = 0;
mut G_files: i64 = 0;
mut G_maxdepth: i64 = 0;
mut G_sawskipped: bool = false;

func visit_all[e: walk::Entry] return[walk::Action] {
    set G_seen += 1;
    if[walk::is_dir[e.kind]] { set G_dirs += 1; } else { set G_files += 1; };
    if[e.depth > G_maxdepth] { set G_maxdepth = e.depth; };
    if[strings::contains[e.path, "/skip/"]] { set G_sawskipped = true; };
    return walk::Action.Continue;
}

func visit_skip[e: walk::Entry] return[walk::Action] {
    if[strings::contains[e.path, "/skip/"]] { set G_sawskipped = true; };
    if[strings::ends_with[e.path, "/skip"]] { return walk::Action.Skip; };
    return walk::Action.Continue;
}

func visit_stop[e: walk::Entry] return[walk::Action] {
    set G_seen += 1;
    if[G_seen == 3] { return walk::Action.Stop; };
    return walk::Action.Continue;
}

func test_walk[] {
    sh["cd \"$0\" && mkdir -p t/a/b t/skip/deep && touch t/1.sig t/a/2.sig t/a/b/3.sig t/skip/x t/skip/deep/y && ln -s .. t/a/loop"];
    match walk::walk[p["/t/"], visit_all] {
        Ok[n] => { test::eq[n, G_seen]; },
        Err[e] => { test::check[false, "walk"]; },
    };
    // t, a, b, skip, deep = 5 dirs; 1.sig 2.sig 3.sig x y + the link = 6
    test::eq[G_dirs, 5];
    test::eq[G_files, 6];
    test::eq[G_maxdepth, 3];
    test::check[G_sawskipped, "visited skip/"];
    set G_sawskipped = false;
    // t 1.sig a 2.sig b 3.sig loop skip: 8
    match walk::walk[p["/t"], visit_skip] {
        Ok[n] => { test::eq[n, 8]; },
        Err[e] => { test::check[false, "walk skip"]; },
    };
    test::check[!G_sawskipped, "Skip leaves out the contents"];
    set G_seen = 0;
    match walk::walk[p["/t"], visit_stop] {
        Ok[n] => { test::eq[n, 3]; },
        Err[e] => { test::check[false, "walk stop"]; },
    };
    match walk::walk[p["/nope"], visit_all] {
        Ok[n] => { test::check[false, "missing root"]; },
        Err[e] => { },
    };
}

mut G_log: array[i64, 3];
mut G_lastlen: i64 = 0;

func capture[l: log::Level, msg: str] {
    set G_log[log::level_rank[l]] += 1;
    set G_lastlen = msg.len as i64;
}

func test_log[] {
    log::set_handler[capture];
    log::info[["a", "bc"]];
    test::eq[G_lastlen, 3];
    log::warn[["w"]];
    log::error[["e"]];
    log::set_min_level[log::Level.Warn];
    log::info[["dropped"]];
    log::warn[["kept"]];
    test::eq[G_log[0], 1];
    test::eq[G_log[1], 2];
    test::eq[G_log[2], 1];
    log::set_min_level[log::Level.Info];
    log::quiet[];
    log::error[["silent"]];
    test::eq[G_log[2], 1];
    test::check[!cmd::echo_enabled[], "quiet stops the echo"];
}

func test_kind_of[] {
    sh["cd \"$0\" && touch f && mkdir -p d && ln -sf f l"];
    match walk::kind_of[p["/f"]] { Ok[k] => { test::check[!walk::is_dir[k], "file"]; }, Err[e] => { test::check[false, "f"]; }, };
    match walk::kind_of[p["/d"]] { Ok[k] => { test::check[walk::is_dir[k], "dir"]; }, Err[e] => { test::check[false, "d"]; }, };
}

func test_teardown[] {
    mut c = cmd::new[];
    c.arg["rm"];  c.arg["-rf"];  c.arg[dir[]];
    c.run[];
}
