/*
 * tests/term/composer_headless.sig — term::composer: soft wrap, growing with
 * its text, movement across wrapped rows, selection, words, kill and yank,
 * undo, paste and submit. tests/harness/term.sig compares what it prints with
 * composer_headless.out.
 */
use[std::io];
use[term::composer];
use[term::input];
use[term::layout];
use[term::test_host];
use[term::ui];

func step[p: noescape ptr[test_host::host], c: noescape ptr[composer::Composer], name: str] {
    p.frame[];
    expr a = p.app[];
    a.label["top", layout::style[]];
    expr sent = composer::view[a, ui::id["prompt"], c, layout::style[], "Ask anything"];
    a.label["end", layout::style[]];
    if[sent] {
        io::print["sent <", c.text[], ">\n"];
        c.clear[];
    };
    p.present[];
    if[name.len > 0] {
        io::print["--- ", name, "\n", p.snapshot[]];
    };
}

func main[] {
    mut h  = test_host::host_new[14, 8];
    expr p = addr[h];
    mut cm = composer::new[4];
    expr c = addr[cm];

    step[p, c, "empty"];
    p.type_text["the quick brown fox jumps over"];
    step[p, c, ""];
    step[p, c, "wrapped"];
    p.key[input::KEY_UP, 0];
    p.key[input::KEY_UP, 0];
    p.type_text["^"];
    step[p, c, ""];
    step[p, c, "two rows up"];
    p.key[input::KEY_END, 0];
    p.key[119, input::MOD_CTRL]; // Ctrl+W
    step[p, c, ""];
    step[p, c, "word killed"];
    p.key[121, input::MOD_CTRL]; // Ctrl+Y
    p.key[121, input::MOD_CTRL];
    step[p, c, ""];
    step[p, c, "yanked twice"];
    p.key[122, input::MOD_CTRL]; // Ctrl+Z
    p.key[122, input::MOD_CTRL];
    p.key[122, input::MOD_CTRL];
    step[p, c, ""];
    step[p, c, "undone"];
    p.key[input::KEY_LEFT, input::MOD_CTRL | input::MOD_SHIFT];
    p.type_text["cat"];
    step[p, c, ""];
    step[p, c, "selection replaced"];
    p.paste["\n\tsecond\r\nthird\nfourth\nfifth"];
    step[p, c, ""];
    step[p, c, "scrolled to the cursor"];
    p.click[2, 1];
    step[p, c, ""];
    p.type_text["*"];
    step[p, c, ""];
    step[p, c, "clicked and typed"];
    p.key[input::KEY_ENTER, 0];
    step[p, c, ""];
    step[p, c, "after submit"];

    // far past the first allocation
    mut i: i64 = 0;
    limit[i < 300][i += 1] {
        p.paste["0123456789"];
        step[p, c, ""];
    };
    io::print["length ", c.text[].len as i64, "\n"];
}
