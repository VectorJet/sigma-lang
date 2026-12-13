// std::fs::ignore: gitignore rule matching and the ignore-aware walk.
// flags: --test
// args: -q
// expect-out: test result: ok. 3 passed; 0 failed; 0 filtered out
use[std::fs::ignore];
use[std::fs::dir];
use[std::script];
use[std::fs::path];
use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];

func rules[body: str] return[ignore::ignore] {
    mut ig = ignore::new[heap::default_allocator[]];
    match ig.add_text["", body] {
        Ok[_] => {},
        Err[e] => { test::check[false, "add_text"]; },
    };
    return ig;
}

func test_basic[] {
    mut ig = rules["# comment\n\n*.o\n!keep.o\nbuild/\n/top.txt\ndoc/*.html\ntrail\\ \n\\#hash\n\\!bang\n"];
    test::check[ig.is_ignored["a.o", false], "*.o"];
    test::check[ig.is_ignored["src/deep/a.o", false], "*.o deep"];
    test::check[!ig.is_ignored["keep.o", false], "negated"];
    test::check[!ig.is_ignored["src/keep.o", false], "negated deep"];
    test::check[ig.is_ignored["build", true], "dir only"];
    test::check[!ig.is_ignored["build", false], "dir only, a file"];
    test::check[ig.is_ignored["x/build/y.c", false], "under ignored dir"];
    test::check[ig.is_ignored["top.txt", false], "anchored"];
    test::check[!ig.is_ignored["sub/top.txt", false], "anchored, deeper"];
    test::check[ig.is_ignored["doc/a.html", false], "middle slash"];
    test::check[!ig.is_ignored["doc/sub/a.html", false], "star stops at slash"];
    test::check[!ig.is_ignored["x/doc/a.html", false], "middle slash anchors"];
    test::check[ig.is_ignored["trail ", false], "escaped trailing space"];
    test::check[ig.is_ignored["#hash", false] && ig.is_ignored["!bang", false], "escapes"];
    test::eq[ig.match_path["c.c", false], ignore::NONE];
    test::eq[ig.match_path["keep.o", false], ignore::INCLUDE];
    ig.deinit[];
}

func test_wild[] {
    mut ig = rules["**/logs\n**/cache/*.tmp\nabc/**\na/**/z\n[a-c]?.txt\n[!x]y\nfoo**bar\n"];
    test::check[ig.is_ignored["logs", true] && ig.is_ignored["p/q/logs", false], "leading **"];
    test::check[ig.is_ignored["cache/x.tmp", false] && ig.is_ignored["r/cache/x.tmp", false], "**/ mid"];
    test::check[ig.is_ignored["abc/x", false] && ig.is_ignored["abc/x/y", false], "trailing **"];
    test::check[ig.match_path["abc", true] != ignore::IGNORE, "trailing ** not the dir"];
    test::check[ig.is_ignored["a/z", false] && ig.is_ignored["a/b/c/z", false], "/**/"];
    test::check[ig.is_ignored["b1.txt", false] && !ig.is_ignored["d1.txt", false], "class"];
    test::check[ig.is_ignored["zy", false] && !ig.is_ignored["xy", false], "negated class"];
    test::check[ig.is_ignored["fooXbar", false] && !ig.is_ignored["foo/bar", false], "** in a name"];
    ig.deinit[];
    // the last matching rule wins; deeper bases
    mut j = rules["*.log\n"];
    match j.add_text["sub", "!x.log\n/only\n"] { Ok[_] => {}, Err[e] => {}, };
    test::check[j.is_ignored["x.log", false], "root still ignores"];
    test::check[!j.is_ignored["sub/x.log", false], "sub re-includes"];
    test::check[j.is_ignored["sub/only", false] && !j.is_ignored["sub/a/only", false] && !j.is_ignored["only", false], "anchored to base"];
    expr n = j.count[];
    j.truncate[1];
    test::eq[j.count[], 1];
    test::check[j.is_ignored["sub/x.log", false], "truncated"];
    test::eq[n, 3];
    j.deinit[];
}

func tree[] return[own str!_] {
    expr root = script::temp_dir["ignore-test"]?;
    expr r = root[..];
    expr files: array[str, 12] = ["a.c", "a.o", "keep.o", "build/out.c", "src/m.c", "src/m.o",
        "src/gen/g.c", "src/.gitignore", ".git/HEAD", ".hidden", "deep/x/y/z.c", "src/sub/n.c"];
    over[i = 0 until 12] {
        expr p = text::join[[r, "/", files[i]], ""]?;
        dir::create_dir_all[path::parent[p[..]]]?;
        script::write[p[..], "x\n"]?;
        text::free[p];
    };
    expr gi = text::join[[r, "/.gitignore"], ""]?;
    script::write[gi[..], "*.o\n!keep.o\nbuild/\n"]?;
    text::free[gi];
    expr si = text::join[[r, "/src/.gitignore"], ""]?;
    script::write[si[..], "gen/\nsub\n"]?;
    text::free[si];
    expr ex = text::join[[r, "/.git/info/exclude"], ""]?;
    dir::create_dir_all[path::parent[ex[..]]]?;
    script::write[ex[..], "deep/x/\n"]?;
    text::free[ex];
    return Ok[root];
}

func walk_case[] return[i64!_] {
    expr root = tree[]?;
    expr all  = ignore::glob[root[..], "", ignore::DEFAULT]?;
    expr got  = script::sort_lines[all[..]]?;
    expr want = text::join[[root[..], "/.gitignore\n", root[..], "/.hidden\n", root[..], "/a.c\n", root[..], "/keep.o\n",
        root[..], "/src/.gitignore\n", root[..], "/src/m.c\n"], ""]?;
    test::eq_str[got[..], want[..]];
    expr cs  = ignore::glob[root[..], "*.c", ignore::DEFAULT | ignore::SKIP_HIDDEN]?;
    expr csg = script::sort_lines[cs[..]]?;
    expr w2  = text::join[[root[..], "/a.c\n", root[..], "/src/m.c\n"], ""]?;
    test::eq_str[csg[..], w2[..]];
    // without reading .gitignore files: everything but .git
    expr raw = ignore::glob[root[..], "**/*.c", ignore::SKIP_GIT]?;
    test::eq[strings::count_byte[raw[..], 10], 6];
    script::remove_tree[root[..]]?;
    return Ok[0];
}

func test_walk[] {
    match walk_case[] {
        Ok[_] => {},
        Err[e] => { test::check[false, "walk"]; },
    };
}
