// term::dsl + term::test_host: key specs, breakpoints, components, split drag,
// headless snapshots, and the ui_host effect handler.
// flags: --test
// args: -q
use[std::core::strings];
use[term::dsl];
use[term::test_host];
use[term::layout];
use[term::screen];
use[term::input];
use[term::keymap];
use[ui_host from term::test_host];

func test_keyspec_parse[] {
    expr a = dsl::parse_keyspec["ctrl+s"];
    test::check[a.ok, "ctrl+s parses"];
    test::eq[a.count, 1];
    test::eq[a.codes[0], 115];
    test::eq[a.mods[0], input::MOD_CTRL];

    expr b = dsl::parse_keyspec["g g"];
    test::check[b.ok, "chord parses"];
    test::eq[b.count, 2];
    test::eq[b.codes[0], 103];
    test::eq[b.codes[1], 103];

    expr c = dsl::parse_keyspec["alt+enter"];
    test::check[c.ok, "alt+enter parses"];
    test::eq[c.codes[0], input::KEY_ENTER];
    test::eq[c.mods[0], input::MOD_ALT];

    expr d = dsl::parse_keyspec["F5"];
    test::check[d.ok, "F5 parses"];
    test::eq[d.codes[0], input::KEY_F1 + 4];

    expr e = dsl::parse_keyspec["shift+tab"];
    test::eq[e.codes[0], input::KEY_TAB];
    test::eq[e.mods[0], input::MOD_SHIFT];

    test::check[!dsl::parse_keyspec[""].ok, "empty spec rejected"];
    test::check[!dsl::parse_keyspec["ctrl+bogus"].ok, "unknown key rejected"];
}

func test_keys_dispatch[] {
    mut keys = dsl::keys_new[16];
    expr k = addr[keys];
    test::check[k.bind["ctrl+s", 10], "bind ctrl+s"];
    test::check[k.bind["g g", 11], "bind g g"];
    test::eq[k.dispatch[0, 115, input::MOD_CTRL, 0], 10];
    test::eq[k.dispatch[0, 103, 0, 10], keymap::PENDING];
    test::eq[k.dispatch[0, 103, 0, 20], 11];
}

func test_breakpoints[] {
    test::eq[dsl::width_bp[30], dsl::W_NARROW];
    test::eq[dsl::width_bp[50], dsl::W_COMPACT];
    test::eq[dsl::width_bp[90], dsl::W_MEDIUM];
    test::eq[dsl::width_bp[140], dsl::W_WIDE];
    test::eq[dsl::height_bp[8], dsl::H_SHORT];
    test::eq[dsl::height_bp[20], dsl::H_NORMAL];
    test::eq[dsl::height_bp[40], dsl::H_TALL];
    test::eq[dsl::choose_w[30, 1, 2, 3], 1];
    test::eq[dsl::choose_w[90, 1, 2, 3], 2];
    test::eq[dsl::choose_h[40, 1, 2, 3], 3];
    mut r = dsl::responsive_new[50, 10];
    test::check[r.compact[], "50 columns is compact"];
    test::check[r.short[], "10 rows is short"];
    test::eq[r.columns[1, 2, 3], 1];
}

func test_host_snapshot[] {
    mut h = test_host::host_new[24, 6];
    expr hp = addr[h];
    hp.frame[];
    expr v0 = hp.view[];
    v0.box["root", layout::style[].column[].grow[]];
    v0.label["Hello headless", layout::style[].bold[]];
    v0.status_bar["ready", "q quit"];
    v0.close[];
    hp.present[];
    expr s = hp.snapshot[];
    test::check[strings::contains[s, "Hello headless"], "label rendered"];
    test::check[strings::contains[s, "ready"], "status text rendered"];
    test::check[strings::contains[s, "q quit"], "status hints rendered"];
    test::check[strings::contains[hp.cells[], "attr="], "cell snapshot has attributes"];
    test::check[strings::contains[hp.row[1], "Hello headless"], "row snapshot"];
}

func test_host_input_and_select[] {
    mut h = test_host::host_new[30, 10];
    expr hp = addr[h];
    expr items: array[str, 3] = ["one", "two", "three"];
    hp.frame[];
    draw_form[hp, items[..]];
    hp.type_text["abc"];
    hp.key[13, 0];
    hp.frame[];
    draw_form[hp, items[..]];
    expr vp = hp.view[];
    test::eq_str[vp.input_text["name"], "abc"];
    hp.key[input::KEY_TAB, 0];
    hp.frame[];
    draw_form[hp, items[..]];
    hp.key[input::KEY_DOWN, 0];
    hp.frame[];
    draw_form[hp, items[..]];
    test::eq[vp.select_index["pick"], 1];
    vp.toggle_set["on", true];
    test::check[vp.toggle_on["on"], "toggle state kept"];
    hp.resize[80, 24];
    hp.frame[];
    test::eq[hp.view[].w_bp[], dsl::W_MEDIUM];
    test::eq[hp.view[].height[], 24];
}


func draw_form[hp: noescape ptr[test_host::host], items: slice[str]] {
    expr v = hp.view[];
    v.col["c", layout::style[].grow[]];
    v.input["name", 12];
    v.select["pick", items, 3];
    v.close[];
    hp.present[];
}

func draw_modal[hp: noescape ptr[test_host::host]] {
    expr v = hp.view[];
    v.col["root", layout::style[].grow[]];
    v.modal["dlg", "Confirm", 16, 5];
    v.label["Save now?", layout::style[]];
    v.modal_close[];
    v.toast_bar[layout::style[]];
    v.close[];
    hp.present[];
}

func test_split_drag[] {
    mut h = test_host::host_new[20, 6];
    expr hp = addr[h];
    hp.frame[];
    draw_split[hp];
    expr vp = hp.view[];
    test::eq[vp.split_ratio["split"], 50];
    test::check[strings::contains[hp.snapshot[], "left"], "left pane"];
    test::check[strings::contains[hp.snapshot[], "right"], "right pane"];
    // press on the divider (column 10 at 50% of 20), drag right, release
    hp.mouse[input::MOUSE_DOWN, 0, 10, 1, 0];
    hp.frame[];
    draw_split[hp];
    hp.mouse[input::MOUSE_DRAG, 0, 14, 1, 0];
    hp.frame[];
    draw_split[hp];
    hp.mouse[input::MOUSE_UP, 0, 14, 1, 0];
    hp.frame[];
    draw_split[hp];
    test::check[vp.split_ratio["split"] != 50, "divider drag changes the ratio"];
}

func draw_split[hp: noescape ptr[test_host::host]] {
    expr v = hp.view[];
    v.col["root", layout::style[].grow[]];
    v.split_pane["split", false, layout::style[].grow[]];
    v.split_pane_a["split", layout::style[].column[].pad_x[1]];
    v.label["left", layout::style[]];
    v.close[];
    v.split_pane_divider["split"];
    v.split_pane_b["split", layout::style[].column[].pad_x[1]];
    v.label["right", layout::style[]];
    v.close[];
    v.close[];
    v.close[];
    hp.present[];
}

func test_modal_toast[] {
    mut h = test_host::host_new[30, 10];
    expr hp = addr[h];
    hp.frame[];
    draw_modal[hp];
    expr s = hp.snapshot[];
    test::check[strings::contains[s, "Confirm"], "modal title"];
    test::check[strings::contains[s, "Save now?"], "modal body"];
    expr vp = hp.view[];
    vp.toast_show["Saved", 5000];
    test::check[vp.toast_active[], "toast active"];
    hp.frame[];
    draw_modal[hp];
    test::check[strings::contains[hp.snapshot[], "Saved"], "toast drawn"];
}

@unsafe func test_effect_handler[] {
    mut h = test_host::host_new[20, 4];
    expr hp = addr[h];
    handle {
        effect_body[0];
    } with {
        ui_host.frame[t] => { resume hp.frame[]; },
        ui_host.present[] => { hp.present[]; resume; },
        ui_host.app_addr[] => { resume hp.app_addr[]; },
        ui_host.key[c, m] => { hp.key[c, m]; resume; },
        ui_host.type_text[s] => { hp.type_text[s]; resume; },
        ui_host.mouse[a, b, x, y, m] => { hp.mouse[a, b, x, y, m]; resume; },
        ui_host.resize[w, hh] => { hp.resize[w, hh]; resume; },
    };
    test::check[strings::contains[hp.snapshot[], "effect"], "effect body painted the frame"];
}

@unsafe func effect_body[ctx: i64] {
    if[ui_host.frame[0]] {
        expr vp = bitcast[ui_host.app_addr[], ptr[dsl::dsl]];
        vp.box["b", layout::style[].grow[]];
        vp.label["effect", layout::style[]];
        vp.close[];
        ui_host.present[];
        ui_host.key[97, 0];
        ui_host.resize[30, 8];
    };
}
