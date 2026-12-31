/*
 * tests/term/widgets_headless.sig — borders by side and character, floating
 * elements, placeholders, the prompt widget and a component's own focus,
 * run headless; tests/harness/term.sig compares what it prints with
 * widgets_headless.out.
 */
use[std::io];
use[term::input];
use[term::layout];
use[term::screen];
use[term::test_host];
use[term::ui];

// left and right rails with a foot, a one row bottom edge, a titled top
func borders[hp: noescape ptr[test_host::host]] {
    expr a  = hp.app[];
    expr fg = screen::default_fg[];
    expr v  = a.open[0, layout::style[].column[].width[20].height[3].border[screen::BORDER_HEAVY, fg].border_sides[layout::SIDE_LEFT].border_char[layout::CHAR_BOTTOM_LEFT, 0x2579].pad[0]];
    a.label["left rail", layout::style[]];
    a.close[];
    a.open[0, layout::style[].width[20].height[1].border[screen::BORDER_SINGLE, fg].border_sides[layout::SIDE_LEFT + layout::SIDE_BOTTOM].border_char[layout::CHAR_BOTTOM_LEFT, 0x2579].border_char[layout::CHAR_BOTTOM, 0x2580]];
    a.close[];
    a.open[0, layout::style[].column[].width[20].border[screen::BORDER_SINGLE, fg].border_sides[layout::SIDE_RIGHT]];
    a.label["right rail", layout::style[]];
    a.label["two rows", layout::style[]];
    a.close[];
    a.open[0, layout::style[].column[].width[20].border[screen::BORDER_ROUNDED, fg].border_sides[layout::SIDE_TOP + layout::SIDE_LEFT]];
    a.title["Top"];
    a.label["top and left", layout::style[]];
    a.close[];
    hp.present[];
}

// a popup over a box, one at an offset, and one under it with a higher z
func floats[hp: noescape ptr[test_host::host]] {
    expr a  = hp.app[];
    expr fg = screen::default_fg[];
    expr bg = screen::indexed[0];
    a.label["row 0 ..................", layout::style[]];
    a.label["row 1 ..................", layout::style[]];
    a.label["row 2 ..................", layout::style[]];
    a.label["row 3 ..................", layout::style[]];
    a.open[ui::id["box"], layout::style[].column[].width[24].border[screen::BORDER_SINGLE, fg]];
    a.label["prompt", layout::style[]];
    a.open[ui::id["popup"], layout::style[].column[].float_above[1].pct_x[50].bg[bg].border[screen::BORDER_ROUNDED, fg]];
    a.label["above", layout::style[]];
    a.close[];
    a.open[ui::id["badge"], layout::style[].float_at[14, 0 - 3].z[1].bg[bg]];
    a.label["[at]", layout::style[]];
    a.close[];
    a.close[];
    a.label["after the box", layout::style[]];
    hp.present[];
}

func fields[hp: noescape ptr[test_host::host], one: noescape ptr[ui::textbox], many: noescape ptr[ui::textbox]] {
    expr a = hp.app[];
    a.input_hint[ui::id["one"], one, 20, "name"];
    a.textarea_hint[ui::id["many"], many, 2, "notes"];
    hp.present[];
}

func prompt_frame[hp: noescape ptr[test_host::host], tb: noescape ptr[ui::textbox]] {
    hp.frame[];
    expr a = hp.app[];
    if[a.prompt[ui::id["prompt"], tb, 4, "Ask anything"]] {
        io::print["submitted <", tb.text[], ">\n"];
        tb.clear[];
    };
    hp.present[];
}

func focus_frame[hp: noescape ptr[test_host::host]] {
    hp.frame[];
    expr a = hp.app[];
    a.button[ui::id["first"], "first"];
    a.add_focus[ui::id["mine"]];
    mut mark = "mine";
    if[a.focused[ui::id["mine"]]] {
        set mark = "MINE";
    };
    a.label[mark, layout::style[]];
    hp.present[];
}

func main[] {
    mut h1  = test_host::host_new[24, 10];
    expr p1 = addr[h1];
    p1.frame[];
    borders[p1];
    io::print["--- borders\n", p1.snapshot[]];

    mut h2  = test_host::host_new[30, 9];
    expr p2 = addr[h2];
    p2.frame[];
    floats[p2];
    io::print["--- floats\n", p2.snapshot[]];
    // the popup covers rows 1..3: a click there is its, not the text's
    p2.click[3, 2];
    p2.frame[];
    expr a2 = p2.app[];
    io::print["popup clicked ", a2.clicked[ui::id["popup"]], ", box clicked ", a2.clicked[ui::id["box"]], "\n"];
    floats[p2];

    mut h3   = test_host::host_new[24, 4];
    expr p3  = addr[h3];
    mut one  = ui::textbox_new[64];
    mut many = ui::textbox_new[64];
    p3.frame[];
    fields[p3, addr[one], addr[many]];
    io::print["--- hints\n", p3.snapshot[]];
    p3.type_text["ab"];
    p3.frame[];
    fields[p3, addr[one], addr[many]];
    io::print["--- typed\n", p3.snapshot[]];

    mut h4  = test_host::host_new[24, 4];
    expr p4 = addr[h4];
    mut tb  = ui::textbox_new[64];
    prompt_frame[p4, addr[tb]];
    io::print["--- prompt\n", p4.snapshot[]];
    p4.type_text["a"];
    p4.key[input::KEY_ENTER, input::MOD_SHIFT];
    p4.type_text["b"];
    p4.key[input::KEY_ENTER, input::MOD_ALT];
    p4.type_text["c"];
    p4.key[106, input::MOD_CTRL];
    p4.type_text["d"];
    prompt_frame[p4, addr[tb]];
    io::print["--- four lines\n", p4.snapshot[]];
    p4.key[input::KEY_ENTER, 0];
    prompt_frame[p4, addr[tb]];
    io::print["--- sent\n", p4.snapshot[]];

    mut h5  = test_host::host_new[12, 2];
    expr p5 = addr[h5];
    focus_frame[p5];
    io::print["--- focus\n", p5.snapshot[]];
    p5.key[input::KEY_TAB, 0];
    focus_frame[p5];
    io::print["--- tab\n", p5.snapshot[]];

    mut h6  = test_host::host_new[20, 3];
    expr p6 = addr[h6];
    p6.frame[];
    expr a6 = p6.app[];
    a6.open[0, layout::style[].row[]];
    a6.label["ab    ", layout::style[]];
    a6.label["|", layout::style[]];
    a6.close[];
    a6.open[0, layout::style[].column[].align[layout::CENTER, layout::START].width[20]];
    a6.label["X    ", layout::style[]];
    a6.label["XXXXX", layout::style[]];
    a6.close[];
    p6.present[];
    io::print["--- trailing spaces\n", p6.snapshot[]];
}
