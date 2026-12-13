/*
 * std/fmt/printf — Go-style percent directives over the shared value engine.
 *
 * This is deliberately a second syntax frontend. It shares FormatSpec and
 * value rendering with brace formatting but keeps Go's `%` grammar out of the
 * Rust-shaped `{}` parser.
 */

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::value];
use[std::io::writer];

private func emit_str[w: writer::writer, s: str] return[i64!error::FormatError] {
    return error::map_core[w.write_str[s]];
}

private func emit_byte[w: writer::writer, c: u8] return[i64!error::FormatError] {
    return error::map_core[w.write_byte[c]];
}

private func is_digit[c: u8] return[bool] { return c >= 48 && c <= 57; }

private func parse_index[pattern: str, start: i64, finish: i64] return[i64!error::FormatError] {
    if[start >= finish] { return Err[error::FormatError.ArgumentIndex]; };
    mut index: i64 = 0;
    mut pos        = start;
    limit[pos < finish][pos += 1] {
        expr c = pattern[pos] as u8;
        if[!is_digit[c]] { return Err[error::FormatError.ArgumentIndex]; };
        if[index > 100000] { return Err[error::FormatError.LimitExceeded]; };
        set index = index * 10 + (c - 48) as i64;
    };
    if[index == 0] { return Err[error::FormatError.ArgumentIndex]; };
    return Ok[index - 1];
}

// Position in the pattern and argument bookkeeping shared by all directives.
store Cursor {
    mut pos:        i64;
    mut next_arg:   i64;
    mut used_index: bool;
}

// A `[n]` argument index at c.pos: its zero-based value; c.pos moves past `]`.
private func bracket_index[pattern: str, c: mut Cursor] return[i64!error::FormatError] {
    expr len  = pattern.len as i64;
    mut close = c.pos + 1;
    limit[close < len && pattern[close] != 93][close += 1] {};
    if[close >= len] { return Err[error::FormatError.InvalidFormat]; };
    expr index       = parse_index[pattern, c.pos + 1, close]?;
    set c.used_index = true;
    set c.pos        = close + 1;
    return Ok[index];
}

// The index of the argument a `*` consumes: the leading `[n]` if one is
// pending, else the next sequential argument.
private func star_argument[c: mut Cursor, leading: bool, selected: i64] return[i64] {
    if[leading] { return selected; };
    expr index = c.next_arg;
    set c.next_arg += 1;
    return index;
}

// Collect Go's flags directly into FormatSpec. Do not stringify and
// reparse them through the brace grammar: the two syntaxes differ.
private func parse_flags[pattern: str, c: mut Cursor, options: spec::FormatSpec] {
    expr len  = pattern.len as i64;
    mut left  = false;
    mut plus  = false;
    mut space = false;
    mut sharp = false;
    mut zero  = false;
    limit[c.pos < len] {
        expr ch = pattern[c.pos] as u8;
        if[ch == 45] { set left = true; }
        elif[ch == 43] { set plus = true; }
        elif[ch == 32] { set space = true; }
        elif[ch == 35] { set sharp = true; }
        elif[ch == 48] { set zero = true; }
        else { break; };
        set c.pos += 1;
    };
    if[left] { options.set_align[1]; };
    if[plus] { options.set_sign[1]; } elif[space] { options.set_sign[2]; };
    if[sharp] { options.set_alternate[true]; };
    if[zero && !left] { options.set_zero_pad[true]; };
}

// A decimal run at c.pos (capped); -1 when there are no digits.
private func parse_count[pattern: str, c: mut Cursor] return[i64!error::FormatError] {
    expr len       = pattern.len as i64;
    mut value: i64 = 0;
    mut digits     = false;
    limit[c.pos < len && is_digit[pattern[c.pos] as u8]] {
        if[value > 100000] { return Err[error::FormatError.LimitExceeded]; };
        set value  = value * 10 + ((pattern[c.pos] as u8 - 48) as i64);
        set digits = true;
        set c.pos += 1;
    };
    if[value > 1000000] { return Err[error::FormatError.LimitExceeded]; };
    if[!digits] { return Ok[0 - 1]; };
    return Ok[value];
}

// Width is either a decimal literal or `*` (consumes an argument). Returns
// the `*` argument index, or -1.
private func parse_width[
    pattern: str,
    c: mut Cursor,
    options: spec::FormatSpec,
    leading: bool,
    selected: i64,
] return[i64!error::FormatError] {
    if[c.pos < (pattern.len as i64) && pattern[c.pos] == 42] {
        options.set_width[0 - 2];
        set c.pos += 1;
        return Ok[star_argument[c, leading, selected]];
    };
    expr width = parse_count[pattern, c]?;
    if[width >= 0] { options.set_width[width]; };
    return Ok[0 - 1];
}

// `.prec`, `.*` or `.[n]*`. Returns the `*` argument index, or -1.
private func parse_precision[pattern: str, c: mut Cursor, options: spec::FormatSpec] return[i64!error::FormatError] {
    expr len = pattern.len as i64;
    if[c.pos >= len || pattern[c.pos] != 46] { return Ok[0 - 1]; };
    set c.pos += 1;
    mut index: i64 = 0 - 1;
    if[c.pos < len && pattern[c.pos] == 91] { set index = bracket_index[pattern, c]?; };
    if[c.pos < len && pattern[c.pos] == 42] {
        options.set_precision[0 - 2];
        set c.pos += 1;
        return Ok[star_argument[c, index >= 0, index]];
    };
    expr precision = parse_count[pattern, c]?;
    if[precision < 0] { options.set_precision[0]; } else { options.set_precision[precision]; };
    return Ok[index];
}

// Normalize the verb (%F -> f, %O -> o with alternate) into options.
private func apply_verb[original: u8, options: spec::FormatSpec] return[u8!error::FormatError] {
    mut verb = original;
    if[verb == 70] { set verb = 102; };
    if[verb == 79] { set verb = 111; };
    if[verb != 118 && verb != 116 && verb != 100 && verb != 98 && verb != 111 &&
        verb != 120 && verb != 88 && verb != 99 && verb != 63 && verb != 113 && verb != 85 &&
        verb != 115 && verb != 112 && verb != 102 && verb != 101 && verb != 69 &&
        verb != 103 && verb != 71 && verb != 84] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    options.set_verb[verb];
    if[verb == 115 || verb == 113] { options.set_byte_precision[true]; };
    if[original == 79] { options.set_alternate[true]; };
    return Ok[verb];
}

// The integer a `*` names; marks it used for the extra-argument check.
private func star_value[args: noescape slice[any], index: i64, c: mut Cursor] return[i64!error::FormatError] {
    if[index < 0 || index >= (args.len as i64)] { return Err[error::FormatError.MissingArgument]; };
    mut n: i64 = 0;
    @unsafe { set n = value::integer_argument[args[index]]?; };
    if[index >= c.next_arg] { set c.next_arg = index + 1; };
    return Ok[n];
}

// Resolve dynamic width and precision before the value operand.
private func resolve_stars[
    args: noescape slice[any],
    c: mut Cursor,
    options: spec::FormatSpec,
    width_arg: i64,
    precision_arg: i64,
] return[i64!error::FormatError] {
    if[options.width[] == (0 - 2)] {
        mut width = star_value[args, width_arg, c]?;
        if[width < 0] {
            if[width == (0 - 9223372036854775807 - 1)] { return Err[error::FormatError.LimitExceeded]; };
            set width = 0 - width;
            options.set_align[1];
            options.disable_zero_pad[];
        };
        if[width > 1000000] { return Err[error::FormatError.LimitExceeded]; };
        options.set_width[width];
    };
    if[options.precision[] == (0 - 2)] {
        mut precision = star_value[args, precision_arg, c]?;
        if[precision < 0] { set precision = 0 - 1; };
        if[precision > 1000000] { return Err[error::FormatError.LimitExceeded]; };
        options.set_precision[precision];
    };
    return Ok[0];
}

// One directive; c.pos is just past its `%`.
private func format_directive[
    w: writer::writer,
    pattern: str,
    args: noescape slice[any],
    c: mut Cursor,
] return[i64!error::FormatError] {
    expr len          = pattern.len as i64;
    mut selected: i64 = 0;
    mut explicit      = false;
    mut leading_index = false;
    // Go's one-based positional index immediately after `%`, e.g. %[2]d.
    if[pattern[c.pos] == 91] {
        set selected      = bracket_index[pattern, c]?;
        set explicit      = true;
        set leading_index = true;
    };
    mut options = spec::default_spec[];
    parse_flags[pattern, c, options];
    expr width_arg = parse_width[pattern, c, options, leading_index, selected]?;
    // A leading index taken by `*` no longer selects the value.
    if[width_arg >= 0 && leading_index] { set explicit = false; };
    expr precision_arg = parse_precision[pattern, c, options]?;
    // Go also permits a value index after flags/width/precision.
    if[c.pos < len && pattern[c.pos] == 91] {
        set selected = bracket_index[pattern, c]?;
        set explicit = true;
    };
    if[c.pos >= len] { return Err[error::FormatError.InvalidFormat]; };
    expr verb = apply_verb[pattern[c.pos] as u8, options]?;
    set c.pos += 1;
    resolve_stars[args, c, options, width_arg, precision_arg]?;

    if[!explicit] {
        set selected = c.next_arg;
        set c.next_arg += 1;
    } elif[selected >= c.next_arg] {
        set c.next_arg = selected + 1;
    };
    if[selected < 0 || selected >= (args.len as i64)] {
        if[explicit] { return Err[error::FormatError.ArgumentIndex]; };
        return Err[error::FormatError.MissingArgument];
    };
    if[verb == 84] { return Ok[value::write_type[w, args[selected]]?]; };
    return Ok[value::write_value[w, args[selected], options]?];
}

// Format using the Go `fmt.Printf` directive family. Supported verbs are
// `%v`, `%t`, `%d`, `%b`, `%o`/`%O`, `%x`/`%X`, `%c`, `%q`, `%U`, `%s`,
// `%p`, `%f`/`%F`, `%e`/`%E`, `%g`/`%G`, `%T`, and `%%`.
func formatf_to[w: writer::writer, pattern: str, args: noescape slice[any]] return[i64!error::FormatError] {
    mut c          = Cursor[pos = 0, next_arg = 0, used_index = false];
    mut total: i64 = 0;
    expr len       = pattern.len as i64;
    limit[c.pos < len] {
        if[pattern[c.pos] != 37] {
            expr start = c.pos;
            limit[c.pos < len && pattern[c.pos] != 37][c.pos += 1] {};
            set total += emit_str[w, pattern[start until c.pos]]?;
            continue;
        };
        set c.pos += 1;
        if[c.pos >= len] { return Err[error::FormatError.InvalidFormat]; };
        if[pattern[c.pos] == 37] {
            set total += emit_byte[w, 37]?;
            set c.pos += 1;
            continue;
        };
        set total += format_directive[w, pattern, args, c]?;
    };
    if[!c.used_index && c.next_arg != (args.len as i64)] {
        return Err[error::FormatError.ExtraArgument];
    };
    return Ok[total];
}
