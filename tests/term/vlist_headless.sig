/*
 * tests/term/vlist_headless.sig — term::vlist: follows the end as items
 * arrive, holds its place when scrolled up, returns to following at the
 * bottom, jumps, and declares only what is near the view of 100000 items.
 * tests/harness/term.sig compares what it prints with vlist_headless.out.
 */
use[std::io];
use[term::input];
use[term::layout];
use[term::test_host];
use[term::ui];
use[term::vlist];

expr NAMES: array[str, 3] = ["alpha", "beta", "gamma"];

mut G_declared: i64 = 0;

// item i is one, two or three rows
func frame[p: noescape ptr[test_host::host], l: noescape ptr[vlist::List], count: i64] {
    p.frame[];
    expr a = p.app[];
    vlist::begin[a, ui::id["log"], l, count, layout::style[].grow[]];
    mut i = l.first;
    set G_declared = l.stop - l.first;
    limit[i < l.stop][i += 1] {
        vlist::item[a, l, i];
        mut r: i64 = 0;
        limit[r <= i % 3][r += 1] {
            expr n = a.open[0, layout::style[].row[]];
            a.label["item ", layout::style[]];
            number[a, i];
            a.label[" ", layout::style[]];
            a.label[NAMES[r], layout::style[]];
            a.close[];
        };
        a.close[];
    };
    vlist::end[a, l];
    p.present[];
}

func number[a: noescape ptr[ui::app], n: i64] {
    mut text: array[u8, 20];
    mut v     = n;
    mut at: i64 = 20;
    limit[at > 0] {
        set at -= 1;
        set text[at] = (48 + v % 10) as u8;
        set v /= 10;
        if[v == 0] {
            break;
        };
    };
    a.label[text[(at as u64) until 20] as str, layout::style[]];
}

func show[p: noescape ptr[test_host::host], l: noescape ptr[vlist::List], count: i64, name: str] {
    frame[p, l, count];
    frame[p, l, count];
    io::print["--- ", name, "\n", p.snapshot[]];
}

func wheel[p: noescape ptr[test_host::host], l: noescape ptr[vlist::List], count: i64, down: i64] {
    p.mouse[input::MOUSE_SCROLL, down, 2, 2, 0];
    frame[p, l, count];
}

func main[] {
    mut h  = test_host::host_new[20, 8];
    expr p = addr[h];
    mut ls = vlist::new[];
    expr l = addr[ls];

    show[p, l, 2, "two items"];
    show[p, l, 30, "thirty: at the end"];
    show[p, l, 31, "one more arrives"];
    wheel[p, l, 31, 0];
    show[p, l, 31, "wheeled up"];
    show[p, l, 60, "more arrive while scrolled up"];
    wheel[p, l, 60, 0];
    wheel[p, l, 60, 0];
    wheel[p, l, 60, 0];
    show[p, l, 60, "up further"];
    wheel[p, l, 60, 1];
    show[p, l, 60, "down one step"];
    l.jump[0];
    show[p, l, 60, "jumped to the start"];
    l.to_end[];
    show[p, l, 60, "end"];
    wheel[p, l, 60, 0];
    wheel[p, l, 60, 1];
    wheel[p, l, 60, 1];
    show[p, l, 61, "down to the bottom follows again"];
    io::print["following ", l.following[], "\n"];
    show[p, l, 100000, "a hundred thousand"];
    io::print["declared fewer than 20: ", G_declared < 20, "\n"];
    l.jump[50000];
    show[p, l, 100000, "jumped to the middle"];
    io::print["declared fewer than 20: ", G_declared < 20, "\n"];
}
