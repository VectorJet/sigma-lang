// std::text::diff: Myers line diff, edit scripts and unified output.
// flags: --test
// args: -q
// expect-out: test result: ok. 4 passed; 0 failed; 0 filtered out
use[std::text::diff];
use[std::collections::text];
use[std::num::prng];
use[std::alloc::heap];

func unified_r[a: str, b: str] return[own str!_] {
    mut d  = diff::lines[a, b]?;
    expr s = d.unified[a, b, "a", "b", 3]?;
    d.deinit[];
    return Ok[s];
}

func check_unified[a: str, b: str, want: str] {
    match unified_r[a, b] {
        Ok[s] => {
            test::eq_str[s[..], want];
            text::free[s];
        },
        Err[e] => { test::check[false, "diff failed"]; },
    };
}

func dist[a: str, b: str] return[i64] {
    match diff::lines[a, b] {
        Ok[d] => {
            expr n = d.distance[];
            d.deinit[];
            return n;
        },
        Err[e] => {},
    };
    return -1;
}

func test_basic[] {
    test::eq[dist["", ""], 0];
    test::eq[dist["a\nb\nc\n", "a\nb\nc\n"], 0];
    test::eq[dist["", "x\n"], 1];
    test::eq[dist["a\nb\nc\na\nb\nb\na\n", "c\nb\na\nb\na\nc\n"], 5]; // Myers' paper: D = 5
    test::eq[dist["a\n", "a"], 2];
}

func test_unified[] {
    check_unified["a\nb\nc\nd\n", "a\nB\nc\nd\ne\n", "--- a\n+++ b\n@@ -1,4 +1,5 @@\n a\n-b\n+B\n c\n d\n+e\n"];
    check_unified["x\n", "y", "--- a\n+++ b\n@@ -1 +1 @@\n-x\n+y\n\\ No newline at end of file\n"];
    check_unified["same\n", "same\n", ""];
    check_unified["", "new\n", "--- a\n+++ b\n@@ -0,0 +1 @@\n+new\n"];
}

func hunks[] return[i64!_] {
    // two changes far apart give two hunks
    mut b = text::builder_new[heap::default_allocator[]];
    mut c = text::builder_new[heap::default_allocator[]];
    over[i = 0 until 20] {
        mut buf: array[u8, 2];
        set buf[0] = (97 + i) as u8;
        set buf[1] = 10;
        b.append[buf[..] as str]?;
        if[i == 2 || i == 15] {
            c.append["X\n"]?;
        } else {
            c.append[buf[..] as str]?;
        };
    };
    expr x = b.to_owned[]?;
    expr y = c.to_owned[]?;
    check_unified[x[..], y[..], "--- a\n+++ b\n@@ -1,6 +1,6 @@\n a\n b\n-c\n+X\n d\n e\n f\n@@ -13,7 +13,7 @@\n m\n n\n o\n-p\n+X\n q\n r\n s\n"];
    text::free[x];
    text::free[y];
    b.release[];
    c.release[];
    return Ok[0];
}

func test_hunks[] {
    match hunks[] {
        Ok[_] => {},
        Err[e] => { test::check[false, "hunks"]; },
    };
}

// random edits: the script replays a into b and is no longer than the edits made
func random[] return[i64!_] {
    mut r = prng::new[99];
    over[round = 0 until 200] {
        mut b     = text::builder_new[heap::default_allocator[]];
        mut c     = text::builder_new[heap::default_allocator[]];
        mut edits = 0;
        expr n    = r.below[30] as i64;
        over[i = 0 until n] {
            mut buf: array[u8, 2];
            set buf[0] = (97 + r.below[4] as i64) as u8;
            set buf[1] = 10;
            expr what = r.below[5];
            if[what == 0] {
                b.append[buf[..] as str]?;
                set edits += 1;
            } else {
                if[what == 1] {
                    c.append["z\n"]?;
                    set edits += 1;
                };
                b.append[buf[..] as str]?;
                c.append[buf[..] as str]?;
            };
        };
        expr x = b.to_owned[]?;
        expr y = c.to_owned[]?;
        mut d  = diff::lines[x[..], y[..]]?;
        test::check[d.distance[] <= edits, "not minimal"];
        mut out = text::builder_new[heap::default_allocator[]];
        mut pa  = 0;
        mut pb  = 0;
        over[k = 0 until d.count[]] {
            expr e = d.get[k];
            test::check[e.a == pa && e.b == pb, "runs in order"];
            if[e.kind == diff::EQUAL] {
                test::eq_str[x[e.a * 2 until (e.a + e.n) * 2] as str, y[e.b * 2 until (e.b + e.n) * 2] as str];
                out.append[x[e.a * 2 until (e.a + e.n) * 2] as str]?;
                set pa += e.n;
                set pb += e.n;
            };
            if[e.kind == diff::DELETE] {
                set pa += e.n;
            };
            if[e.kind == diff::INSERT] {
                out.append[y[e.b * 2 until (e.b + e.n) * 2] as str]?;
                set pb += e.n;
            };
        };
        expr got = out.to_owned[]?;
        test::eq_str[got[..], y[..]];
        text::free[got];
        out.release[];
        d.deinit[];
        text::free[x];
        text::free[y];
        b.release[];
        c.release[];
    };
    return Ok[0];
}

func test_random[] {
    match random[] {
        Ok[_] => {},
        Err[e] => { test::check[false, "random"]; },
    };
}
