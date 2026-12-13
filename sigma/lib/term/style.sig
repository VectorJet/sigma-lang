/*
 * term/style — allocation-free, composable styled text (inspired by
 * owo-colors, Chalk, colored and anstyle).
 *
 * Style values are plain data. Chain foreground/background, modifiers,
 * underline variants and independent underline color, then write to any
 * std::io::writer. Nesting works naturally by writing a new style and then
 * the enclosing style again; every write is reset-safe.
 *
 *   expr warning = style::new[].bright_yellow[].bold[];
 *   style::out[warning, "warning"]?;
 *   expr typo = style::new[].underline_curly[].underline_color[color::RED];
 */
mode[functional];
use[std::core::errors];
use[std::io::writer];
use[std::io::format];
use[std::io::terminal];
use[term::color];

const BOLD: i64      = 2;
const DIM: i64       = 4;
const ITALIC: i64    = 8;
const UNDERLINE: i64 = 16;
const BLINK: i64     = 32;
const REVERSE: i64   = 128;
const HIDDEN: i64    = 256;
const STRIKE: i64    = 512;

const UL_NONE: i64   = 0;
const UL_SINGLE: i64 = 1;
const UL_DOUBLE: i64 = 2;
const UL_CURLY: i64  = 3;
const UL_DOTTED: i64 = 4;
const UL_DASHED: i64 = 5;

store Style {
    mut fore:            color::Color;
    mut back:            color::Color;
    mut flags:           i64;
    mut underline_fg:    color::Color;
    mut underline_kind:  i64;
    mut has_overline:    bool;
    mut visibility_only: bool;

    op is_plain[self: Style] return[bool] {
        return self.flags == 0 && self.fore.is_default[] && self.back.is_default[] &&
            self.underline_fg.is_default[] && !self.has_overline;
    }

    op fg[self: Style, c: color::Color] return[Style] {
        mut s = self; set s.fore = c; return s;
    }
    op bg[self: Style, c: color::Color] return[Style] {
        mut s = self; set s.back = c; return s;
    }
    op with[self: Style, f: i64] return[Style] {
        mut s = self; set s.flags = s.flags | f; return s;
    }
    op reset[self: Style] return[Style] { return new[]; }
    op clear[self: Style] return[Style] { return new[]; }
    op visible[self: Style] return[Style] { mut s = self; set s.visibility_only = true; return s; }
    op visible_only[self: Style] return[Style] { return self.visible[]; }

    op bold[self: Style] return[Style] { return self.with[BOLD]; }
    op dim[self: Style] return[Style] { return self.with[DIM]; }
    op italic[self: Style] return[Style] { return self.with[ITALIC]; }
    op underline[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags | UNDERLINE; set s.underline_kind = UL_SINGLE; return s;
    }
    op underline_double[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags | UNDERLINE; set s.underline_kind = UL_DOUBLE; return s;
    }
    op underline_curly[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags | UNDERLINE; set s.underline_kind = UL_CURLY; return s;
    }
    op underline_dotted[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags | UNDERLINE; set s.underline_kind = UL_DOTTED; return s;
    }
    op underline_dashed[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags | UNDERLINE; set s.underline_kind = UL_DASHED; return s;
    }
    op no_underline[self: Style] return[Style] {
        mut s = self; set s.flags = s.flags & (~UNDERLINE); set s.underline_kind = UL_NONE; set s.underline_fg = color::default_color[]; return s;
    }
    op underline_color[self: Style, c: color::Color] return[Style] {
        mut s = self; set s.underline_fg = c; return s;
    }
    op overline[self: Style] return[Style] { mut s = self; set s.has_overline = true; return s; }
    op no_overline[self: Style] return[Style] { mut s = self; set s.has_overline = false; return s; }
    op blink[self: Style] return[Style] { return self.with[BLINK]; }
    op reverse[self: Style] return[Style] { return self.with[REVERSE]; }
    op hidden[self: Style] return[Style] { return self.with[HIDDEN]; }
    op strike[self: Style] return[Style] { return self.with[STRIKE]; }

    // Standard and bright foreground colors.
    op black[self: Style] return[Style] { return self.fg[color::basic[color::BLACK]]; }
    op red[self: Style] return[Style] { return self.fg[color::basic[color::RED]]; }
    op green[self: Style] return[Style] { return self.fg[color::basic[color::GREEN]]; }
    op yellow[self: Style] return[Style] { return self.fg[color::basic[color::YELLOW]]; }
    op blue[self: Style] return[Style] { return self.fg[color::basic[color::BLUE]]; }
    op magenta[self: Style] return[Style] { return self.fg[color::basic[color::MAGENTA]]; }
    op cyan[self: Style] return[Style] { return self.fg[color::basic[color::CYAN]]; }
    op white[self: Style] return[Style] { return self.fg[color::basic[color::WHITE]]; }
    op bright_black[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::BLACK]]; }
    op bright_red[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::RED]]; }
    op bright_green[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::GREEN]]; }
    op bright_yellow[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::YELLOW]]; }
    op bright_blue[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::BLUE]]; }
    op bright_magenta[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::MAGENTA]]; }
    op bright_cyan[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::CYAN]]; }
    op bright_white[self: Style] return[Style] { return self.fg[color::basic[color::BRIGHT + color::WHITE]]; }

    // Chalk / colored-style background convenience methods.
    op on_black[self: Style] return[Style] { return self.bg[color::basic[color::BLACK]]; }
    op on_red[self: Style] return[Style] { return self.bg[color::basic[color::RED]]; }
    op on_green[self: Style] return[Style] { return self.bg[color::basic[color::GREEN]]; }
    op on_yellow[self: Style] return[Style] { return self.bg[color::basic[color::YELLOW]]; }
    op on_blue[self: Style] return[Style] { return self.bg[color::basic[color::BLUE]]; }
    op on_magenta[self: Style] return[Style] { return self.bg[color::basic[color::MAGENTA]]; }
    op on_cyan[self: Style] return[Style] { return self.bg[color::basic[color::CYAN]]; }
    op on_white[self: Style] return[Style] { return self.bg[color::basic[color::WHITE]]; }
    op on_bright_black[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::BLACK]]; }
    op on_bright_red[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::RED]]; }
    op on_bright_green[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::GREEN]]; }
    op on_bright_yellow[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::YELLOW]]; }
    op on_bright_blue[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::BLUE]]; }
    op on_bright_magenta[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::MAGENTA]]; }
    op on_bright_cyan[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::CYAN]]; }
    op on_bright_white[self: Style] return[Style] { return self.bg[color::basic[color::BRIGHT + color::WHITE]]; }
}

func new[] return[Style] {
    return Style[
        fore = color::default_color[],
        back = color::default_color[],
        flags = 0,
        underline_fg = color::default_color[],
        underline_kind = UL_NONE,
        has_overline = false,
        visibility_only = false,
    ];
}

private func write_underline_color[w: writer::writer, c: color::Color] return[i64!errors::CoreError] {
    mut n = w.write_str["58;5;"]?;
    if[c.kind == color::KIND_BASIC] {
        set n += format::write_i64[w, c.value]?;
    } else if[c.kind == color::KIND_XTERM] {
        set n += format::write_i64[w, c.value]?;
    } else if[c.kind == color::KIND_RGB] {
        // Replace the 256-color selector with the RGB selector.
        return Err[errors::CoreError.InvalidArgument];
    };
    return Ok[n];
}

// ESC [ <params> m; all attributes and colors share one SGR sequence.
func write_start[w: writer::writer, s: Style, level: i64] return[i64!errors::CoreError] {
    @unsafe {
        if[level <= terminal::COLOR_NONE || s.is_plain[]] { return Ok[0]; };
        mut n         = w.write_str["\x1b["]?;
        mut first     = true;
        mut code: i64 = 1;
        limit[code <= 9][code += 1] {
            if[(s.flags & (1 << code)) != 0] {
                if[!first] { set n += w.write_str[";"]?; };
                if[code == 4 && s.underline_kind > UL_SINGLE] {
                    set n += w.write_str["4:"]?;
                    set n += format::write_i64[w, s.underline_kind]?;
                } else {
                    set n += format::write_i64[w, code]?;
                };
                set first = false;
            };
        };
        if[s.has_overline] {
            if[!first] { set n += w.write_str[";"]?; };
            set n += w.write_str["53"]?;
            set first = false;
        };
        expr fg = color::downsample[s.fore, level];
        if[!fg.is_default[]] {
            if[!first] { set n += w.write_str[";"]?; };
            set n += color::write_params[w, fg, false]?;
            set first = false;
        };
        expr bg = color::downsample[s.back, level];
        if[!bg.is_default[]] {
            if[!first] { set n += w.write_str[";"]?; };
            set n += color::write_params[w, bg, true]?;
            set first = false;
        };
        expr ul = color::downsample[s.underline_fg, level];
        if[!ul.is_default[]] {
            if[!first] { set n += w.write_str[";"]?; };
            if[ul.kind == color::KIND_RGB] {
                set n += w.write_str["58;2;"]?;
                set n += format::write_i64[w, (ul.value >> 16) & 255]?;
                set n += w.write_str[";"]?;
                set n += format::write_i64[w, (ul.value >> 8) & 255]?;
                set n += w.write_str[";"]?;
                set n += format::write_i64[w, ul.value & 255]?;
            } else {
                set n += write_underline_color[w, ul]?;
            };
            set first = false;
        };
        if[first] {
            set n += w.write_str["0m"]?;
            return Ok[n];
        };
        set n += w.write_str["m"]?;
        return Ok[n];
    };
}

func write_end[w: writer::writer, s: Style, level: i64] return[i64!errors::CoreError] {
    @unsafe {
        if[level <= terminal::COLOR_NONE || s.is_plain[]] { return Ok[0]; };
        return w.write_str["\x1b[0m"];
    };
}

func write[w: writer::writer, s: Style, text: str, level: i64] return[i64!errors::CoreError] {
    @unsafe {
        if[s.visibility_only && level <= terminal::COLOR_NONE] { return Ok[0]; };
        mut n = write_start[w, s, level]?;
        set n += w.write_str[text]?;
        set n += write_end[w, s, level]?;
        return Ok[n];
    };
}

const OVERRIDE_AUTO: i64 = 0 - 1;
mut G_override: i64      = 0 - 1;

func set_override[level: i64] {
    @unsafe { set G_override = level; };
}

func level_for[fd: i64] return[i64] {
    @unsafe {
        if[G_override >= 0] { return G_override; };
        return terminal::color_level[fd];
    };
}

func out[s: Style, text: str] return[i64!errors::CoreError] {
    @unsafe { return write[writer::stdout[], s, text, level_for[1]]; };
}

func err[s: Style, text: str] return[i64!errors::CoreError] {
    @unsafe { return write[writer::stderr[], s, text, level_for[2]]; };
}
