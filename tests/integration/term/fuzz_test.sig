// random input through the parser, editor and markdown: no block may be indexed out of range
// flags: --test
// args: -q
use[term::markdown];
use[term::editor];
use[term::input];
use[term::screen];
use[std::collections::block];

mut G_seed: i64 = 88172645463325252;

func rnd[n: i64] return[i64] {
    set G_seed = G_seed ^^ (G_seed << 13);
    set G_seed = G_seed ^^ ((G_seed >> 7) & 144115188075855871);
    set G_seed = G_seed ^^ (G_seed << 17);
    return ((G_seed >> 1) & 4611686018427387903) % n;
}

func test_parser[] {
    mut p = input::parser_new[];
    expr pp = addr[p];
    mut s = input::sink_new[64, 65536];
    expr sp = addr[s];
    expr soup = "\x1b[<0123456789;:?$~MmuABCDEFPO]_\\ \x07\x18\x1a200~201~abc";
    expr bytes = block::alloc[4096];
    mut now: i64 = 1000000;
    over[round = 0 until 6000] {
        expr len = rnd[64];
        over[i = 0 until len] {
            expr k = rnd[10];
            mut b = soup[rnd[soup.len as i64]] as i64;
            if[k == 0] { set b = rnd[256]; } elif[k == 1] { set b = 27; };
            block::put_byte[bytes, i, b];
        };
        if[rnd[20] == 0] { set now += 500000000; };
        if[rnd[50] == 0] { pp.set_expect[rnd[64]]; };
        mut off: i64 = 0;
        limit {
            sp.clear[];
            expr used = pp.feed[bytes.from[off], len - off, now, sp];
            set off += used;
            if[off >= len || used == 0 && sp.count == 0] { break; };
        };
    };
}

expr PIECES: array[str, 20] = ["a", " ", "\n", "\n\n", "# ", "- ", "> ", "```", "|", "---", "**", "_", "`", "[x](http://a)", "日本", "👍🏽", "\t", "1. ", "===", "- [x] "];

func test_editor[] {
    mut doc = editor::buffer_new[128, 4];
    expr d = addr[doc];
    over[round = 0 until 5000] {
        expr k = rnd[14];
        expr ext = rnd[2] == 0;
        if[k < 4] { d.insert[PIECES[rnd[20]]]; }
        elif[k == 4] { d.move_left[ext]; }
        elif[k == 5] { d.move_right[ext]; }
        elif[k == 6] { d.undo[]; }
        elif[k == 7] { d.redo[]; }
        elif[k == 8] { d.set_cursor[rnd[200] - 30, ext]; }
        elif[k == 9] { d.replace[rnd[200] - 30, rnd[60] - 10, PIECES[rnd[20]]]; }
        elif[k == 10] { d.kill[rnd[200] - 30, rnd[200] - 30]; }
        elif[k == 11] { d.yank[]; }
        else { d.word_start[rnd[150]]; d.paragraph_down[rnd[150]]; };
    };
}

func test_markdown[] {
    mut buf = screen::buffer_new[30, 8];
    expr b = addr[buf];
    over[doc = 0 until 50] {
        mut md = markdown::markdown_new[64];
        expr m = addr[md];
        over[i = 0 until 1 + rnd[150]] {
            m.append[PIECES[rnd[20]]];
            if[rnd[6] == 0] {
                expr w = 1 + rnd[30];
                m.scroll_by[rnd[11] - 5];
                m.draw[b, 0, 0, w, 1 + rnd[8]];
            };
        };
        m.finish[];
        m.draw[b, 0, 0, 1 + rnd[30], 8];
    };
}
