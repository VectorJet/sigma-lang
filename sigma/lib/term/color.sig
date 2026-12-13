/*
 * term/color — terminal colors and their downsampling (after owo-colors'
 * colors/ and ansi-styles' conversions).
 *
 * A color is one of: the terminal default, one of the 16 base colors
 * (0-7 normal, 8-15 bright), an entry of the xterm 256-color palette, or a
 * 24-bit RGB value. When the stream supports less than the color needs
 * (terminal::color_level), it is downsampled: RGB -> 256 -> 16 -> nothing.
 *
 *   color::rgb[255, 128, 0]   color::xterm[208]   color::RED   color::bright[color::RED]
 */

mode[functional];

use[std::core::errors];
use[std::io::writer];
use[std::io::format];
use[std::io::terminal];
use[std::core::strings];

// the kinds of color
const KIND_DEFAULT: i64 = 0;
const KIND_BASIC: i64   = 1;
const KIND_XTERM: i64   = 2;
const KIND_RGB: i64     = 3;

// kind, and the value: a base index 0-15, a palette index 0-255, or
// 0xRRGGBB
store Color {
    kind:  i64;
    value: i64;

    op is_default[self: Color] return[bool] {
        return self.kind == KIND_DEFAULT;
    }
}

func default_color[] return[Color] {
    return Color[kind = KIND_DEFAULT, value = 0];
}

// one of the 16 base colors, 0-15
func basic[i: i64] return[Color] {
    return Color[kind = KIND_BASIC, value = i & 15];
}

func xterm[i: i64] return[Color] {
    return Color[kind = KIND_XTERM, value = i & 255];
}

func rgb[r: i64, g: i64, b: i64] return[Color] {
    return Color[kind = KIND_RGB, value = ((r & 255) << 16) | ((g & 255) << 8) | (b & 255)];
}

// 0xRRGGBB
func hex[v: i64] return[Color] {
    return Color[kind = KIND_RGB, value = v & 16777215];
}

// the base color indices
const BLACK: i64   = 0;
const RED: i64     = 1;
const GREEN: i64   = 2;
const YELLOW: i64  = 3;
const BLUE: i64    = 4;
const MAGENTA: i64 = 5;
const CYAN: i64    = 6;
const WHITE: i64   = 7;

// the bright variant of a base index (BRIGHT + RED is bright red)
const BRIGHT: i64 = 8;

// ---- downsampling ----------------------------------------------------------------------------------------

// the nearest xterm palette entry to an RGB color: the 24-step gray ramp
// for grays, else the 6x6x6 cube
func rgb_to_xterm[v: i64] return[i64] {
    expr r = (v >> 16) & 255;
    expr g = (v >> 8) & 255;
    expr b = v & 255;
    if[r == g && g == b] {
        if[r < 8] {
            return 16;
        };
        if[r > 248] {
            return 231;
        };
        return ((r - 8) * 24 + 123) / 247 + 232;
    };
    return 16 + 36 * ((r * 5 + 127) / 255) + 6 * ((g * 5 + 127) / 255) + (b * 5 + 127) / 255;
}

// the nearest base color (0-15) to an xterm palette entry
func xterm_to_basic[c: i64] return[i64] {
    if[c < 16] {
        return c;
    };
    // components in thousandths
    mut r: i64 = 0;
    mut g: i64 = 0;
    mut b: i64 = 0;
    if[c >= 232] {
        set r = ((c - 232) * 10 + 8) * 1000 / 255;
        set g = r;
        set b = r;
    } else {
        expr k   = c - 16;
        expr rem = k % 36;
        set r    = (k / 36) * 200;
        set g    = (rem / 6) * 200;
        set b    = (rem % 6) * 200;
    };
    mut m = r;
    if[g > m] { set m = g; };
    if[b > m] { set m = b; };
    // bright only when a component is at full strength (ansi-styles)
    if[m == 0] {
        return 0;
    };
    mut bits: i64 = 0;
    if[b >= 500] { set bits = bits | 4; };
    if[g >= 500] { set bits = bits | 2; };
    if[r >= 500] { set bits = bits | 1; };
    if[m == 1000] {
        return bits + 8;
    };
    return bits;
}

// c as the stream at `level` can show it; the default color when it can
// show none
func downsample[c: Color, level: i64] return[Color] {
    if[level <= terminal::COLOR_NONE || c.kind == KIND_DEFAULT] {
        return default_color[];
    };
    if[c.kind == KIND_RGB && level < terminal::COLOR_TRUE] {
        return downsample[xterm[rgb_to_xterm[c.value]], level];
    };
    if[c.kind == KIND_XTERM && level < terminal::COLOR_256] {
        return basic[xterm_to_basic[c.value]];
    };
    return c;
}

// ---- SGR parameters --------------------------------------------------------------------------------------

// the SGR parameters of c as a foreground (bg false) or background color,
// without the ESC [ and m; nothing for the default color. Already
// downsampled: no level check here.
func write_params[w: writer::writer, c: Color, bg: bool] return[i64!errors::CoreError] {
    @unsafe {
        mut base: i64 = 30;
        if[bg] {
            set base = 40;
        };
        if[c.kind == KIND_BASIC] {
            if[c.value < 8] {
                return format::write_i64[w, base + c.value];
            };
            return format::write_i64[w, base + 60 + c.value - 8];
        };
        if[c.kind == KIND_XTERM] {
            mut n = format::write_i64[w, base + 8]?;
            set n += w.write_str[";5;"]?;
            set n += format::write_i64[w, c.value]?;
            return Ok[n];
        };
        if[c.kind == KIND_RGB] {
            mut n = format::write_i64[w, base + 8]?;
            set n += w.write_str[";2;"]?;
            set n += format::write_i64[w, (c.value >> 16) & 255]?;
            set n += w.write_str[";"]?;
            set n += format::write_i64[w, (c.value >> 8) & 255]?;
            set n += w.write_str[";"]?;
            set n += format::write_i64[w, c.value & 255]?;
            return Ok[n];
        };
        return Ok[0];
    };
}

// ---- parsing ---------------------------------------------------------------------------------------------

errset ColorError {
    Invalid;
}

private func hex_digit[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c - 48) as i64; };
    if[c >= 65 && c <= 70] { return (c - 65 + 10) as i64; };
    if[c >= 97 && c <= 102] { return (c - 97 + 10) as i64; };
    return 0 - 1;
}

// ANSI names and #RGB / #RRGGBB. Names are case-insensitive; "purple" is
// the magenta alias and gray/grey map to bright black.
func parse[s: str] return[Color!ColorError] {
    if[s.len == 7 && s[0] == 35] {
        mut v: i64 = 0;
        over[i = 1 until 7] {
            expr d = hex_digit[s[i]];
            if[d < 0] { return Err[ColorError.Invalid]; };
            set v = (v << 4) | d;
        };
        return Ok[hex[v]];
    };
    if[s.len == 4 && s[0] == 35] {
        expr r = hex_digit[s[1]];
        expr g = hex_digit[s[2]];
        expr b = hex_digit[s[3]];
        if[r < 0 || g < 0 || b < 0] { return Err[ColorError.Invalid]; };
        return Ok[rgb[r * 17, g * 17, b * 17]];
    };
    if[strings::equal_fold[s, "black"]] { return Ok[basic[BLACK]]; };
    if[strings::equal_fold[s, "red"]] { return Ok[basic[RED]]; };
    if[strings::equal_fold[s, "green"]] { return Ok[basic[GREEN]]; };
    if[strings::equal_fold[s, "yellow"]] { return Ok[basic[YELLOW]]; };
    if[strings::equal_fold[s, "blue"]] { return Ok[basic[BLUE]]; };
    if[strings::equal_fold[s, "magenta"] || strings::equal_fold[s, "purple"]] { return Ok[basic[MAGENTA]]; };
    if[strings::equal_fold[s, "cyan"]] { return Ok[basic[CYAN]]; };
    if[strings::equal_fold[s, "white"]] { return Ok[basic[WHITE]]; };
    if[strings::equal_fold[s, "bright black"] || strings::equal_fold[s, "gray"] || strings::equal_fold[s, "grey"]] { return Ok[basic[BRIGHT + BLACK]]; };
    if[strings::equal_fold[s, "bright red"]] { return Ok[basic[BRIGHT + RED]]; };
    if[strings::equal_fold[s, "bright green"]] { return Ok[basic[BRIGHT + GREEN]]; };
    if[strings::equal_fold[s, "bright yellow"]] { return Ok[basic[BRIGHT + YELLOW]]; };
    if[strings::equal_fold[s, "bright blue"]] { return Ok[basic[BRIGHT + BLUE]]; };
    if[strings::equal_fold[s, "bright magenta"] || strings::equal_fold[s, "bright purple"]] { return Ok[basic[BRIGHT + MAGENTA]]; };
    if[strings::equal_fold[s, "bright cyan"]] { return Ok[basic[BRIGHT + CYAN]]; };
    if[strings::equal_fold[s, "bright white"]] { return Ok[basic[BRIGHT + WHITE]]; };
    return Err[ColorError.Invalid];
}
