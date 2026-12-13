// std::git::index: index v2/v3/v4 files written by git itself, and corrupt input.
// flags: --test
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[std::git::index];
use[std::script];
use[std::collections::text];
use[std::core::strings];

// a repo with files a, dir/b, dir/c (executable), link -> a; staged at index version v
func make_repo[v: str] return[own str!_] {
    expr root = script::temp_dir["gitidx"]?;
    expr r    = root[..];
    script::run[["git", "-C", r, "init", "-q"]]?;
    expr d = text::join[[r, "/dir"], ""]?;
    script::run[["mkdir", "-p", d[..]]]?;
    expr a = text::join[[r, "/a"], ""]?;
    script::write[a[..], "hello\n"]?;
    expr b = text::join[[r, "/dir/b"], ""]?;
    script::write[b[..], ""]?;
    expr c = text::join[[r, "/dir/c"], ""]?;
    script::write[c[..], "#!/bin/sh\n"]?;
    script::run[["chmod", "+x", c[..]]]?;
    expr l = text::join[[r, "/link"], ""]?;
    script::run[["ln", "-s", "a", l[..]]]?;
    script::run[["git", "-C", r, "add", "."]]?;
    script::run[["git", "-C", r, "update-index", "--index-version", v]]?;
    if[strings::equal[v, "3"]] {
        script::run[["git", "-C", r, "update-index", "--skip-worktree", "dir/b"]]?;
    };
    return Ok[root];
}

func check_repo[v: str, want_version: i64] return[i64!_] {
    expr root = make_repo[v]?;
    expr p    = text::join[[root[..], "/.git/index"], ""]?;
    mut ix    = index::open[p[..]]?;
    test::eq[ix.version, want_version];
    test::eq[ix.count[], 4];
    test::eq_str[ix.name[0], "a"];
    test::eq_str[ix.name[1], "dir/b"];
    test::eq_str[ix.name[2], "dir/c"];
    test::eq_str[ix.name[3], "link"];
    test::eq[ix.entry[0].mode, index::MODE_FILE];
    test::eq[ix.entry[2].mode, index::MODE_EXEC];
    test::eq[ix.entry[3].mode, index::MODE_SYMLINK];
    test::eq[ix.entry[0].size, 6];
    test::eq[ix.entry[0].stage, 0];
    mut hex: array[u8, 64];
    expr k = ix.find["dir/b"];
    test::eq[k, 1];
    expr n = ix.oid_hex[k, hex[..]];
    test::eq_str[hex[0 until n] as str, "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"]; // the empty blob
    expr m = ix.oid_hex[0, hex[..]];
    test::eq_str[hex[0 until m] as str, "ce013625030ba8dba906f756967f9e9ca394464a"]; // "hello\n"
    test::eq[ix.find["dir"], -1];
    test::eq[ix.find["zzz"], -1];
    if[want_version == 3] {
        test::check[(ix.entry[1].flags & index::FLAG_SKIP_WORKTREE) != 0, "skip-worktree"];
    };
    test::check[!ix.has_conflicts[], "no conflicts"];
    ix.deinit[];
    // flip one byte: the checksum catches it
    expr data = script::read[p[..]]?;
    mut copy: array[u8, 4096];
    expr len = strings::len[data[..]];
    over[i = 0 until len] { set copy[i] = data[i]; };
    set copy[20] = copy[20] ^^ 1;
    match index::parse[copy[0 until len] as str, index::HASH_SHA1] {
        Ok[x] => { test::check[false, "corrupt accepted"]; },
        Err[e] => { test::check[e == index::IndexError.BadChecksum, "bad checksum"]; },
    };
    match index::parse[copy[0 until 30] as str, index::HASH_SHA1] {
        Ok[x] => { test::check[false, "short accepted"]; },
        Err[e] => {},
    };
    script::remove_tree[root[..]]?;
    return Ok[0];
}

func test_versions[] {
    script::set_echo[false];
    match script::which["git"] {
        Ok[g] => {},
        Err[e] => { test::skip["git not installed"]; return; },
    };
    match check_repo["2", 2] { Ok[_] => {}, Err[e] => { test::check[false, "v2"]; }, };
    match check_repo["3", 3] { Ok[_] => {}, Err[e] => { test::check[false, "v3"]; }, };
    match check_repo["4", 4] { Ok[_] => {}, Err[e] => { test::check[false, "v4"]; }, };
}

func test_garbage[] {
    match index::parse["not an index at all, clearly; long enough for the header", index::HASH_SHA1] {
        Ok[x] => { test::check[false, "garbage accepted"]; },
        Err[e] => { test::check[e == index::IndexError.NotAnIndex, "signature"]; },
    };
}
