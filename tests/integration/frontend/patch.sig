// std::text::patch: a unified diff (also one that has drifted), apply_patch
// with its Add, Update, Move and Delete, and search-and-replace.
// expect-out: unified 2: one|TWO|three|four|five|six|SEVEN|eight|
// expect-out: drifted 1: zero|zero|a|B|c|
// expect-out: stale hunk 1 not found
// expect-out: add new.txt: hello|world|
// expect-out: update a.py -> b.py: def f():|    return 2|def g():|    pass|    # end|
// expect-out: delete old.txt: nothing written
// expect-out: exact 1: x = 2;|y = 1;|
// expect-out: ambiguous
// expect-out: all 2: z|z|
// expect-out: fuzzy 1:     if a:|        go(2)|done|
// expect-out: missing
use[std::io];
use[std::alloc::heap];
use[std::collections::text];
use[std::text::patch];

// s with '|' for newline
func show[s: str] {
    mut from = 0;
    over[i = 0 until s.len] {
        if[s[i] == 10] {
            io::print[s[from until i as i64], "|"];
            set from = i as i64 + 1;
        };
    };
    io::print[s[from until s.len as i64], "\n"];
}

func unified[label: str, src: str, diff: str] {
    mut out      = text::builder_new[heap::default_allocator[]];
    mut bad: i64 = 0;
    match patch::unified[src, diff, out, addr[bad]] {
        Ok[n] => {
            io::print[label, " ", n, ": "];
            show[out.as_str[]];
        },
        Err[e] => {
            io::print[label, " hunk ", bad, " not found\n"];
        },
    };
    out.release[];
}

func replaced[label: str, src: str, old: str, new: str, all: bool] {
    mut out = text::builder_new[heap::default_allocator[]];
    match patch::replace[src, old, new, all, out] {
        Ok[n] => {
            io::print[label, " ", n, ": "];
            show[out.as_str[]];
        },
        Err[e] => {
            match e {
                patch::PatchError.Ambiguous => { io::print["ambiguous\n"]; },
                _ => { io::print["missing\n"]; },
            };
        },
    };
    out.release[];
}

func planned[text_: str, a: str, b: str, c: str] {
    match patch::parse[text_] {
        Ok[plan] => {
            over[i = 0 until plan.count[]] {
                expr f       = plan.get[i as i64];
                mut out      = text::builder_new[heap::default_allocator[]];
                mut bad: i64 = 0;
                mut src      = a;
                if[i == 1] {
                    set src = b;
                };
                match patch::apply[src, text_, f, out, addr[bad]] {
                    Ok[n] => {
                        if[f.kind == patch::ADD] {
                            io::print["add ", patch::path[text_, f], ": "];
                        } elif[f.kind == patch::UPDATE] {
                            io::print["update ", patch::path[text_, f], " -> ", patch::move_to[text_, f], ": "];
                        } else {
                            io::print["delete ", patch::path[text_, f], ": nothing written"];
                        };
                        show[out.as_str[]];
                    },
                    Err[e] => {
                        io::print["hunk ", bad, " failed\n"];
                    },
                };
                out.release[];
            };
            plan.deinit[];
        },
        Err[e] => {
            io::print["not a patch\n"];
        },
    };
}

func main[] {
    unified[
        "unified",
        "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n",
        "--- a\n+++ b\n@@ -1,3 +1,3 @@\n one\n-two\n+TWO\n three\n@@ -6,3 +6,3 @@\n six\n-seven\n+SEVEN\n eight\n",
    ];
    // two lines were added above since the diff was made
    unified["drifted", "zero\nzero\na\nb\nc\n", "@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n"];
    unified["stale", "a\nb\n", "@@ -1,2 +1,2 @@\n q\n-r\n+s\n"];

    planned[
        "*** Begin Patch\n*** Add File: new.txt\n+hello\n+world\n*** Update File: a.py\n*** Move to: b.py\n@@ def f():\n-    return 1\n+    return 2\n@@\n     pass\n+    # end\n*** Delete File: old.txt\n*** End Patch\n",
        "",
        "def f():\n    return 1\ndef g():\n    pass\n",
        "",
    ];

    replaced["exact", "x = 1;\ny = 1;\n", "x = 1;", "x = 2;", false];
    replaced["one of two", "y\ny\n", "y", "z", false];
    replaced["all", "y\ny\n", "y", "z", true];
    replaced["fuzzy", "    if a:  \n        go(1)\ndone\n", "if a:\n    go(1)\n", "if a:\n    go(2)\n", false];
    replaced["gone", "abc\n", "xyz", "q", false];
}
