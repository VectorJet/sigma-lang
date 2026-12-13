// term::style: modern modifiers, underline variants/colors and no-color visibility.
// flags: --test
// args: -q
use[term::style];
use[term::color];
use[std::io::writer];

func test_curly_underline_truecolor[] {
    @unsafe {
        mut bytes: array[u8, 128];
        mut sink = writer::sink_new[bitcast[addr[bytes[0]], i64], 128];
        expr w = writer::sink_writer[bitcast[addr[sink], i64]];
        expr s = style::new[].underline_curly[].underline_color[color::rgb[255, 128, 0]];
        style::write[w, s, "typo", 3];
        test::eq_str[view[bitcast[addr[bytes[0]], ptr[u8]], sink.used[]] as str, "\x1b[4:3;58;2;255;128;0mtypo\x1b[0m"];
    };
}

func test_overline_and_bright_background[] {
    @unsafe {
        mut bytes: array[u8, 128];
        mut sink = writer::sink_new[bitcast[addr[bytes[0]], i64], 128];
        expr w = writer::sink_writer[bitcast[addr[sink], i64]];
        expr s = style::new[].bright_blue[].on_bright_white[].overline[];
        style::write[w, s, "x", 1];
        test::eq_str[view[bitcast[addr[bytes[0]], ptr[u8]], sink.used[]] as str, "\x1b[53;94;107mx\x1b[0m"];
    };
}

func test_visible_is_silent_without_color[] {
    @unsafe {
        mut bytes: array[u8, 32];
        mut sink = writer::sink_new[bitcast[addr[bytes[0]], i64], 32];
        expr w = writer::sink_writer[bitcast[addr[sink], i64]];
        style::write[w, style::new[].visible_only[], "decorative", 0];
        test::eq[sink.used[], 0];
    };
}
