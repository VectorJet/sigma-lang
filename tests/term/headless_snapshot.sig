/*
 * tests/term/headless_snapshot.sig — a deterministic headless TUI run whose
 * text and cell snapshots are compared by tests/harness/term.sig with
 * harness::golden (run the harness with --bless to update the .out file).
 */
use[std::io];
use[term::dsl];
use[term::input];
use[term::layout];
use[term::test_host];

expr ITEMS: array[str, 3] = ["alpha", "beta", "gamma"];

func draw[hp: noescape ptr[test_host::host]] {
    expr v = hp.view[];
    v.box["panel", layout::style[].column[].grow[].pad[1]];
    v.title["Headless"];
    v.select["list", ITEMS[..], 0];
    v.label[ITEMS[vp_sel[hp]], layout::style[].bold[]];
    v.input["name", 12];
    v.status_bar["ready", "q quit"];
    v.close[];
    hp.present[];
}

func vp_sel[hp: noescape ptr[test_host::host]] return[i64] {
    return hp.view[].select_index["list"];
}

func main[] {
    mut h = test_host::host_new[34, 10];
    expr hp = addr[h];
    hp.frame[];
    draw[hp];
    hp.key[input::KEY_DOWN, 0];
    hp.frame[];
    draw[hp];
    hp.key[input::KEY_TAB, 0];
    hp.frame[];
    draw[hp];
    hp.type_text["buffy"];
    hp.frame[];
    draw[hp];
    io::print[hp.snapshot[]];
    io::print["---\n"];
    io::print[hp.cells[]];
}
