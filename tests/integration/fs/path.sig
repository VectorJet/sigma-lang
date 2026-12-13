// fs/path: basename / dirname (the C library's), Rust's file_name / extension /
// stem / parent / join, lexical normalize, components, and fnmatch.
// expect-out: ok
use[std::io];
use[std::alloc::heap];
use[std::core::strings];
use[std::fs::path];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

func is[a: str, b: str] return[bool] {
    return strings::equal[a, b];
}

@unsafe func joined[a: str, b: str] return[str] {
    match path::join[a, b] {
        Ok[s] => { return s; },
        Err[e] => { return "<oom>"; },
    };
    return "";
}

@unsafe func norm[a: str] return[str] {
    match path::normalize[a] {
        Ok[s] => { return s; },
        Err[e] => { return "<oom>"; },
    };
    return "";
}

func m[pat: str, s: str] return[bool] {
    return path::fnmatch[pat, s, 0];
}

@unsafe func main[] {
    // POSIX basename / dirname (the table from the standard)
    check[is[path::basename["/usr/lib"], "lib"] && is[path::dirname["/usr/lib"], "/usr"], "/usr/lib"];
    check[is[path::basename["/usr/"], "usr"] && is[path::dirname["/usr/"], "/"], "/usr/"];
    check[is[path::basename["usr"], "usr"] && is[path::dirname["usr"], "."], "usr"];
    check[is[path::basename["/"], "/"] && is[path::dirname["/"], "/"], "/"];
    check[is[path::basename["."], "."] && is[path::dirname["."], "."], "."];
    check[is[path::basename[".."], ".."] && is[path::dirname[".."], "."], ".."];
    check[is[path::basename[""], "."] && is[path::dirname[""], "."], "empty"];
    check[is[path::basename["a//b//"], "b"] && is[path::dirname["a//b//"], "a"], "repeated slashes"];
    check[is[path::basename["///"], "/"] && is[path::dirname["///"], "/"], "only slashes"];
    check[is[path::dirname["/a"], "/"] && is[path::dirname["a/b/c"], "a/b"], "dirname of short paths"];

    // Rust's accessors
    check[path::is_absolute["/a"] && !path::is_absolute["a/b"] && path::is_relative["a"] && !path::is_absolute[""], "is_absolute"];
    check[is[path::file_name["/tmp/a.tar.gz"], "a.tar.gz"] && is[path::file_name["a"], "a"] && is[path::file_name["a/"], "a"], "file_name"];
    check[is[path::file_name["/"], ""] && is[path::file_name[""], ""] && is[path::file_name["a/.."], ""], "file_name of nothing"];
    check[is[path::extension["a/b.txt"], "txt"] && is[path::extension["a.tar.gz"], "gz"] && is[path::extension["a/b"], ""] && is[path::extension[".bashrc"], ""] && is[path::extension["a."], ""], "extension"];
    check[is[path::stem["a/b.txt"], "b"] && is[path::stem["a.tar.gz"], "a.tar"] && is[path::stem[".bashrc"], ".bashrc"] && is[path::stem["noext"], "noext"], "stem"];
    check[path::has_extension["x/y.sig", "sig"] && !path::has_extension["x/y.sig", "si"], "has_extension"];
    check[is[path::parent["/a/b"], "/a"] && is[path::parent["/a"], "/"] && is[path::parent["a/b"], "a"] && is[path::parent["a"], ""], "parent"];
    check[is[path::parent["/"], ""] && is[path::parent["a/b/"], "a"] && is[path::parent[""], ""], "parent of the root and of nothing"];

    // components
    check[path::component_count["/a//b/"] == 2 && path::component_count[""] == 0 && path::component_count["/"] == 0 && path::component_count["a/b/c"] == 3, "component_count"];
    check[is[path::component["/usr/local/bin", 0], "usr"] && is[path::component["/usr/local/bin", 2], "bin"] && is[path::component["/usr/local/bin", 3], ""], "component"];

    // join and normalize
    check[is[joined["a", "b"], "a/b"] && is[joined["a/", "b"], "a/b"] && is[joined["a", "/b"], "/b"] && is[joined["", "b"], "b"], "join"];
    check[is[norm["a//b/./c"], "a/b/c"] && is[norm["a/b/../c"], "a/c"] && is[norm["/a/../.."], "/"] && is[norm["../a"], "../a"], "normalize"];
    check[is[norm[""], "."] && is[norm["./"], "."] && is[norm["a/.."], "."] && is[norm["/"], "/"] && is[norm["/a/b/"], "/a/b"] && is[norm["a/../../b"], "../b"], "normalize edge cases"];

    // fnmatch
    check[m["*.sig", "path.sig"] && !m["*.sig", "path.sigx"] && m["*", ""] && m["*", "anything"], "star"];
    check[m["a?c", "abc"] && !m["a?c", "ac"] && !m["a?c", "abbc"], "question mark"];
    check[m["[abc]x", "bx"] && !m["[abc]x", "dx"] && m["[a-c]x", "cx"] && !m["[a-c]x", "dx"], "bracket and range"];
    check[m["[!abc]x", "dx"] && !m["[!abc]x", "ax"] && m["[^abc]x", "zx"], "negated bracket"];
    check[m["[[:digit:]]*", "7up"] && !m["[[:digit:]]*", "up"] && m["[[:alpha:]][[:digit:]]", "a1"] && m["[[:upper:]]", "Q"], "classes"];
    check[m["a*b*c", "aXXbYYc"] && m["a*b*c", "abc"] && !m["a*b*c", "aXXbYY"] && m["*a*", "bab"], "several stars backtrack"];
    check[m["\\*", "*"] && !m["\\*", "a"] && m["a\\?b", "a?b"], "escapes"];
    check[path::fnmatch["\\*", "\\*", path::FNM_NOESCAPE] && !path::fnmatch["\\*", "*", path::FNM_NOESCAPE], "NOESCAPE"];
    check[m["[]]", "]"] && m["[]a]", "a"] && m["[a-]", "-"] && m["[", "["] && !m["[a", "a"], "odd brackets"];
    check[path::fnmatch["*", "a/b", 0] && !path::fnmatch["*", "a/b", path::FNM_PATHNAME] && path::fnmatch["*/*", "a/b", path::FNM_PATHNAME], "PATHNAME: * does not cross /"];
    check[!path::fnmatch["?", "/", path::FNM_PATHNAME] && !path::fnmatch["[/]", "/", path::FNM_PATHNAME] && path::fnmatch["?", "/", 0], "PATHNAME: ? and [] do not match /"];
    check[!path::fnmatch["*", ".hidden", path::FNM_PERIOD] && path::fnmatch[".*", ".hidden", path::FNM_PERIOD] && path::fnmatch["*", "visible", path::FNM_PERIOD], "PERIOD: a leading dot is literal"];
    check[!path::fnmatch["a/*", "a/.x", path::FNM_PATHNAME | path::FNM_PERIOD] && path::fnmatch["a/*", "a/.x", path::FNM_PATHNAME], "PERIOD after a slash with PATHNAME"];
    check[path::fnmatch["HeLLo", "hello", path::FNM_CASEFOLD] && !path::fnmatch["HeLLo", "hello", 0] && path::fnmatch["[A-C]x", "bx", path::FNM_CASEFOLD], "CASEFOLD"];
    check[m["", ""] && !m["", "a"] && !m["a", ""] && m["**", "x"], "empty pattern and string"];
    check[m["*.[ch]", "main.c"] && m["*.[ch]", "x.h"] && !m["*.[ch]", "x.o"] && m["lib*.so.[0-9]", "libc.so.6"], "typical globs"];
    io::print["ok\n"];
}
