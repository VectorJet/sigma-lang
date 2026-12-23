/*
 * std/fmt/format — replacement-field parser and writer orchestration.
 *
 * Grammar: `{{` and `}}` quote braces; fields are `{}`, `{0}`, `{:spec}` or
 * `{0:spec}`. Implicit fields consume arguments sequentially; explicit
 * positional fields do not disturb the implicit cursor.
 */

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::view];
use[std::fmt::value];
use[std::fmt::named];
use[std::io::writer];
use[std::core::strings];
use[std::core::bytes];

private func emit_str[w: writer::writer, s: str] return[i64!error::FormatError] {
    match w.write_str[s] {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[error::from_core[e]]; },
    };
}

private func emit_byte[w: writer::writer, c: u8] return[i64!error::FormatError] {
    match w.write_byte[c] {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[error::from_core[e]]; },
    };
}

private func parse_index[text: str] return[i64!error::FormatError] {
    if[text.len == 0] {
        return Err[error::FormatError.ArgumentIndex];
    };
    mut index: i64 = 0;
    mut i: i64     = 0;
    limit[i < (text.len as i64)][i += 1] {
        expr c = text[i] as u8;
        if[c < 48 || c > 57] {
            return Err[error::FormatError.ArgumentIndex];
        };
        if[index > 100000] {
            return Err[error::FormatError.LimitExceeded];
        };
        set index = index * 10 + (c - 48) as i64;
    };
    return Ok[index];
}

private func numeric_field[text: str] return[bool] {
    if[text.len == 0] { return false; };
    expr c = text[0] as u8;
    return c >= 48 && c <= 57;
}

private func find_named[name: str, args: noescape slice[named::NamedArg]] return[i64] {
    expr key   = strings::hash[name];
    mut i: i64 = 0;
    limit[i < (args.len as i64)][i += 1] {
        if[args[i].key_hash[] == key] {
            return i;
        };
    };
    return 0 - 1;
}

private func find_named_hash[key: u64, args: noescape slice[named::NamedArg]] return[i64] {
    mut i: i64 = 0;
    limit[i < (args.len as i64)][i += 1] {
        if[args[i].key_hash[] == key] { return i; };
    };
    return 0 - 1;
}

private @unsafe func named_integer[key: u64, args: noescape slice[named::NamedArg]] return[i64!error::FormatError] {
    expr index = find_named_hash[key, args];
    if[index < 0] { return Err[error::FormatError.MissingNamedArgument]; };
    return value::integer_argument_at[args[index].type_id[], args[index].address[]];
}

// how far format_to_named is: the next argument for a bare field, whether a
// field named one by its index, and the bytes written
private store Progress {
    mut next_arg:   i64;
    mut used_index: bool;
    mut total:      i64;
}

// The field whose `{` is at pos, when it is more than `{}`; where the
// pattern goes on. Apart from the loop, which most fields never leave.
private func write_field[
    w: writer::writer,
    pattern: str,
    pos: i64,
    args: noescape slice[any],
    named_args: noescape slice[named::NamedArg],
    at: noescape ptr[Progress],
] return[i64!error::FormatError] {
    expr len  = pattern.len as i64;
    mut close = pos + 1;
    limit[close < len && pattern[close] != 125][close += 1] {};
    if[close >= len] {
        return Err[error::FormatError.InvalidFormat];
    };

    expr field              = pattern[(pos + 1) until close];
    mut cursor              = view::cursor_new[field];
    expr argument_text      = cursor.chop_until[58];
    expr has_spec           = argument_text.len < field.len;
    mut argument_index: i64 = 0;
    mut explicit_index      = false;
    mut is_named            = false;
    mut named_index: i64    = 0 - 1;

    mut options = spec::default_spec[];
    if[has_spec] {
        set options = spec::parse[cursor.remaining[]]?;
    };

    // Dynamic width / precision arguments are consumed before the
    // value, matching Go's `*` ordering and Rust's `.*` convention.
    if[options.width[] == (0 - 2)] {
        mut dynamic_width: i64 = 0;
        if[options.width_index[] >= 0] {
            expr index = options.width_index[];
            if[index >= (args.len as i64)] { return Err[error::FormatError.ArgumentIndex]; };
            @unsafe { set dynamic_width = value::integer_argument[args[index]]?; };
            set at.used_index = true;
            if[index >= at.next_arg] { set at.next_arg = index + 1; };
        } elif[options.width_is_named[]] {
            @unsafe { set dynamic_width = named_integer[options.width_named_hash[], named_args]?; };
        } else {
            if[at.next_arg >= (args.len as i64)] { return Err[error::FormatError.MissingArgument]; };
            @unsafe { set dynamic_width = value::integer_argument[args[at.next_arg]]?; };
            set at.next_arg += 1;
        };
        if[dynamic_width < 0] {
            if[dynamic_width == (0 - 9223372036854775807 - 1)] {
                return Err[error::FormatError.LimitExceeded];
            };
            set dynamic_width = 0 - dynamic_width;
            options.set_align[1];
            options.disable_zero_pad[];
        };
        if[dynamic_width > 1000000] {
            return Err[error::FormatError.LimitExceeded];
        };
        options.set_width[dynamic_width];
    };
    if[options.precision[] == (0 - 2)] {
        mut dynamic_precision: i64 = 0;
        if[options.precision_index[] >= 0] {
            expr index = options.precision_index[];
            if[index >= (args.len as i64)] { return Err[error::FormatError.ArgumentIndex]; };
            @unsafe { set dynamic_precision = value::integer_argument[args[index]]?; };
            set at.used_index = true;
            if[index >= at.next_arg] { set at.next_arg = index + 1; };
        } elif[options.precision_is_named[]] {
            @unsafe { set dynamic_precision = named_integer[options.precision_named_hash[], named_args]?; };
        } else {
            if[at.next_arg >= (args.len as i64)] { return Err[error::FormatError.MissingArgument]; };
            @unsafe { set dynamic_precision = value::integer_argument[args[at.next_arg]]?; };
            set at.next_arg += 1;
        };
        if[dynamic_precision < 0] {
            set dynamic_precision = 0 - 1;
        } elif[dynamic_precision > 1000000] {
            return Err[error::FormatError.LimitExceeded];
        };
        options.set_precision[dynamic_precision];
    };

    if[has_spec && argument_text.len > 0] {
        if[numeric_field[argument_text]] {
            set argument_index = parse_index[argument_text]?;
            set explicit_index = true;
        } else {
            set named_index = find_named[argument_text, named_args];
            if[named_index < 0] {
                return Err[error::FormatError.MissingNamedArgument];
            };
            set is_named = true;
        };
    } elif[!has_spec && field.len > 0] {
        if[numeric_field[field]] {
            set argument_index = parse_index[field]?;
            set explicit_index = true;
        } else {
            set named_index = find_named[field, named_args];
            if[named_index < 0] {
                return Err[error::FormatError.MissingNamedArgument];
            };
            set is_named = true;
        };
    } else {
        set argument_index = at.next_arg;
        set at.next_arg += 1;
    };

    if[explicit_index] {
        set at.used_index = true;
        if[argument_index >= at.next_arg] {
            set at.next_arg = argument_index + 1;
        };
    };
    if[!is_named && (argument_index < 0 || argument_index >= (args.len as i64))] {
        if[explicit_index] {
            return Err[error::FormatError.ArgumentIndex];
        };
        return Err[error::FormatError.MissingArgument];
    };

    @unsafe {
        if[is_named] {
            set at.total += value::write_value_at[
                w,
                named_args[named_index].type_id[],
                named_args[named_index].address[],
                options,
            ]?;
        } else {
            set at.total += value::write_value[w, args[argument_index], options]?;
        };
    };
    return Ok[close + 1];
}

// Format `pattern` into any io::writer. `args` is a positional list of
// primitive values erased to `any`; no allocation is performed by this path.
func format_to_named[
    w: writer::writer,
    pattern: str,
    args: noescape slice[any],
    named_args: noescape slice[named::NamedArg],
] return[i64!error::FormatError] {
    mut pos: i64      = 0;
    mut next_arg: i64 = 0;
    mut used_index    = false;
    mut total: i64    = 0;
    expr len          = pattern.len as i64;

    limit[pos < len] {
        expr c = pattern[pos] as u8;
        if[c == 123] {
            if[pos + 1 < len && pattern[pos + 1] == 123] {
                set total += emit_byte[w, 123]?;
                set pos += 2;
                continue;
            };
            // `{}`: no field text to parse, no options to carry
            if[pos + 1 < len && pattern[pos + 1] == 125] {
                if[next_arg >= (args.len as i64)] {
                    return Err[error::FormatError.MissingArgument];
                };
                set total += value::write_plain[w, args[next_arg]]?;
                set next_arg += 1;
                set pos += 2;
                continue;
            };

            // the counts are in memory only for this call
            mut at         = Progress[next_arg = next_arg, used_index = used_index, total = total];
            set pos        = write_field[w, pattern, pos, args, named_args, addr[at]]?;
            set next_arg   = at.next_arg;
            set used_index = at.used_index;
            set total      = at.total;
            continue;
        };

        if[c == 125] {
            if[pos + 1 < len && pattern[pos + 1] == 125] {
                set total += emit_byte[w, 125]?;
                set pos += 2;
                continue;
            };
            return Err[error::FormatError.InvalidFormat];
        };

        // A literal run: straight into a memory sink, else in one writer call.
        @unsafe {
            expr place = w.room[len -% pos];
            if[place != 0] {
                expr n = bytes::copy_until[place, bitcast[pattern.data, i64] +% pos, len -% pos, 123, 125];
                w.took[n];
                set pos   = pos +% n;
                set total = total +% n;
                continue;
            };
        };
        expr start = pos;
        limit[pos < len && pattern[pos] != 123 && pattern[pos] != 125][pos += 1] {};
        set total += emit_str[w, pattern[start until pos]]?;
    };

    // Like Go's Printf, once explicit indexing is used we do not require each
    // supplied argument to have been referenced exactly once.
    if[!used_index && next_arg != (args.len as i64)] {
        return Err[error::FormatError.ExtraArgument];
    };
    return Ok[total];
}

func format_to[w: writer::writer, pattern: str, args: noescape slice[any]] return[i64!error::FormatError] {
    mut empty_named: array[named::NamedArg, 0];
    return format_to_named[w, pattern, args, empty_named[..]];
}
