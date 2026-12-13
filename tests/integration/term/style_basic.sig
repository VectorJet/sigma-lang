// term::color + term::style: SGR output at each color level.
// expect-out-raw: [\x1b[1;31mhi\x1b[0m][\x1b[38;5;214mo\x1b[0m][o][\x1b[38;2;255;128;0;48;5;17mo\x1b[0m][\x1b[93mo\x1b[0m][x]\n
use[std::io];
use[std::io::writer];
use[std::io::terminal];
use[term::color];
use[term::style];
@unsafe func main[] {
    expr w = writer::stdout[];
    expr t = terminal::COLOR_TRUE;
    io::print["["];
    style::write[w, style::new[].red[].bold[], "hi", t];
    io::print["]["];
    style::write[w, style::new[].fg[color::rgb[255, 128, 0]], "o", terminal::COLOR_256];
    io::print["]["];
    style::write[w, style::new[].fg[color::rgb[255, 128, 0]], "o", terminal::COLOR_NONE];
    io::print["]["];
    style::write[w, style::new[].fg[color::hex[16744448]].bg[color::xterm[17]], "o", t];
    io::print["]["];
    style::write[w, style::new[].fg[color::xterm[226]], "o", terminal::COLOR_BASIC];
    io::print["]["];
    style::write[w, style::new[].fg[color::default_color[]].bg[color::xterm[0]], "x", terminal::COLOR_NONE + 0];
    io::print["]\n"];
}
