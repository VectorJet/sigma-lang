/*
 * A tour of the term library: styles, the three color depths, and text laid
 * out in terminal columns. Colors follow the terminal: try it plain, piped
 * (no escapes), and with NO_COLOR=1 or FORCE_COLOR=1/2/3.
 *
 *   build/sigc examples/term/term_demo.sig -o /tmp/term_demo && /tmp/term_demo
 */
use[std::io];
use[std::io::writer];
use[std::io::terminal];
use[term::color];
use[term::style];
use[term::text];

// a heading: bold and underlined
func heading[title: str] {
    style::out[style::new[].bold[].underline[], title];
    io::print["\n"];
}

func main[] {
    expr w     = writer::stdout[];
    expr level = style::level_for[1];

    heading["color level"];
    expr names: array[str, 4] = ["none", "16 colors", "256 colors", "true color"];
    io::print["  this stream gets ", names[level], "\n\n"];

    heading["styles"];
    io::print["  "];
    style::out[style::new[].bold[], "bold"];
    io::print[" "];
    style::out[style::new[].dim[], "dim"];
    io::print[" "];
    style::out[style::new[].italic[], "italic"];
    io::print[" "];
    style::out[style::new[].underline[], "underline"];
    io::print[" "];
    style::out[style::new[].reverse[], "reverse"];
    io::print[" "];
    style::out[style::new[].strike[], "strike"];
    io::print["\n\n"];

    heading["16 colors (normal, then bright)"];
    expr base: array[str, 8] = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"];
    mut row: i64             = 0;
    limit[row < 2][row += 1] {
        io::print["  "];
        mut i: i64 = 0;
        limit[i < 8][i += 1] {
            style::out[style::new[].fg[color::basic[row * color::BRIGHT + i]], base[i]];
            io::print[" "];
        };
        io::print["\n"];
    };
    io::print["\n"];

    heading["xterm 256: the 6x6x6 cube and the gray ramp"];
    mut r: i64 = 0;
    limit[r < 6][r += 1] {
        io::print["  "];
        mut c: i64 = 0;
        limit[c < 36][c += 1] {
            style::out[style::new[].bg[color::xterm[16 + r * 36 + c]], " "];
        };
        io::print["\n"];
    };
    io::print["  "];
    mut g: i64 = 232;
    limit[g < 256][g += 1] {
        style::out[style::new[].bg[color::xterm[g]], "  "];
    };
    io::print["\n\n"];

    heading["24-bit RGB (downsampled when the terminal has less)"];
    io::print["  "];
    mut x: i64 = 0;
    limit[x < 72][x += 1] {
        // red -> green -> blue
        mut rr: i64 = 0;
        mut gg: i64 = 0;
        mut bb: i64 = 0;
        if[x < 36] {
            set rr = 255 - x * 7;
            set gg = x * 7;
        } else {
            set gg = 255 - (x - 36) * 7;
            set bb = (x - 36) * 7;
        };
        style::out[style::new[].bg[color::rgb[rr, gg, bb]], " "];
    };
    io::print["\n\n"];

    heading["text in columns (wide characters count as two)"];
    expr items: array[str, 4] = ["sigc", "日本語", "cafe\xcc\x81", "a name too long for its column"];
    expr notes: array[
        str,
        4,
    ] = ["ascii", "three wide characters", "a combining accent", "truncated with an ellipsis"];
    mut k: i64 = 0;
    limit[k < 4][k += 1] {
        io::print["  |"];
        text::truncate[w, items[k], 12, "…"];
        // pad what truncate left to exactly 12 columns
        expr shown = text::width[items[k]];
        if[shown < 12] {
            text::pad[w, "", 12 - shown, text::ALIGN_LEFT];
        };
        io::print["|"];
        text::pad[w, notes[k], 26, text::ALIGN_RIGHT];
        io::print["|\n"];
    };
    io::print["\n"];

    heading["wrapped to 40 columns"];
    text::wrap[
        w,
        "The term library measures text the way a terminal draws it: escape sequences take no columns, East Asian wide characters take two, and combining marks take none, so padding, truncation and wrapping line up.",
        40,
    ];
    io::print["\n"];
}
