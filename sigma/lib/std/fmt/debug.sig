/*
 * std/fmt/debug — compositional Debug output for aggregate values.
 *
 * Modelled after Rust's DebugList / DebugTuple / DebugStruct builders. These
 * helpers let a user-defined type describe itself without exposing layout or
 * teaching the runtime formatter how to inspect arbitrary memory.
 */

mode[functional];

use[std::core::bytes];
use[std::core::memory];
use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::value];
use[std::io::writer];

private func debug_value[
    w: writer::writer,
    item: noescape any,
    options: spec::FormatSpec,
] return[i64!error::FormatError] {
    return value::write_value[w, item, options];
}

private func indent[w: writer::writer] return[i64!error::FormatError] {
    return error::map_core[w.repeat[32, 4]];
}

// Write "name: ", after ", " when it is not the first field.
private func write_label[w: writer::writer, name: str, first: bool] return[i64!error::FormatError] {
    @unsafe {
        // a memory sink with room takes the three pieces in place
        expr len   = name.len as i64;
        expr place = w.room[len +% 4];
        if[place != 0] {
            mut at: i64 = place;
            if[!first] {
                memory::store_u8[at, 44];
                memory::store_u8[at +% 1, 32];
                set at = at +% 2;
            };
            bytes::copy[at, bitcast[name.data, i64], len];
            set at = at +% len;
            memory::store_u8[at, 58];
            memory::store_u8[at +% 1, 32];
            expr n = at +% 2 -% place;
            w.took[n];
            return Ok[n];
        };
    };
    mut total: i64 = 0;
    if[!first] { set total += error::map_core[w.write_str[", "]]?; };
    set total += error::map_core[w.write_str[name]]?;
    set total += error::map_core[w.write_str[": "]]?;
    return Ok[total];
}

// Write [value, value, ...].
func write_list_with_options[
    w: writer::writer,
    options: spec::FormatSpec,
    items: noescape slice[any],
] return[i64!error::FormatError] {
    mut total: i64 = 0;
    set total += error::map_core[w.write_byte[91]]?;
    if[options.alternate[] && items.len > 0] {
        set total += error::map_core[w.write_byte[10]]?;
    };
    mut i: i64 = 0;
    limit[i < (items.len as i64)][i += 1] {
        if[options.alternate[]] {
            set total += indent[w]?;
        } elif[i > 0] {
            set total += error::map_core[w.write_str[", "]]?;
        };
        set total += debug_value[w, items[i], options]?;
        if[options.alternate[]] {
            set total += error::map_core[w.write_str[",\n"]]?;
        };
    };
    set total += error::map_core[w.write_byte[93]]?;
    return Ok[total];
}

func write_list[w: writer::writer, items: noescape slice[any]] return[i64!error::FormatError] {
    return write_list_with_options[w, spec::debug_spec[], items];
}

// Write Name(value, value), or (value, value) when name is empty. A one-item
// tuple keeps Rust's trailing comma to distinguish it from parentheses.
func write_tuple_with_options[
    w: writer::writer,
    options: spec::FormatSpec,
    name: str,
    items: noescape slice[any],
] return[i64!error::FormatError] {
    mut total: i64 = 0;
    if[name.len > 0] { set total += error::map_core[w.write_str[name]]?; };
    set total += error::map_core[w.write_byte[40]]?;
    if[options.alternate[] && items.len > 0] { set total += error::map_core[w.write_byte[10]]?; };
    mut i: i64 = 0;
    limit[i < (items.len as i64)][i += 1] {
        if[options.alternate[]] {
            set total += indent[w]?;
        } elif[i > 0] {
            set total += error::map_core[w.write_str[", "]]?;
        };
        set total += debug_value[w, items[i], options]?;
        if[options.alternate[]] { set total += error::map_core[w.write_str[",\n"]]?; };
    };
    if[items.len == 1 && !options.alternate[]] { set total += error::map_core[w.write_byte[44]]?; };
    set total += error::map_core[w.write_byte[41]]?;
    return Ok[total];
}

func write_tuple[w: writer::writer, name: str, items: noescape slice[any]] return[i64!error::FormatError] {
    return write_tuple_with_options[w, spec::debug_spec[], name, items];
}

// Write Name { field: value, ... }. Field names and value arrays must have
// equal lengths. Alternate (`#?`) options select a pretty multiline layout.
func write_struct_with_options[
    w: writer::writer,
    options: spec::FormatSpec,
    name: str,
    fields: noescape slice[str],
    items: noescape slice[any],
] return[i64!error::FormatError] {
    if[fields.len != items.len] {
        return Err[error::FormatError.InvalidFormat];
    };
    mut total: i64 = 0;
    mut open: str  = "{";
    if[items.len > 0] {
        set open = "{ ";
        if[options.alternate[]] {
            set open = "{\n";
        };
    };
    if[name.len > 0] {
        set total += error::map_core[w.write_str[name]]?;
        set total += error::map_core[w.write_byte[32]]?;
    };
    set total += error::map_core[w.write_str[open]]?;
    mut i: i64 = 0;
    limit[i < (items.len as i64)][i += 1] {
        if[options.alternate[]] { set total += indent[w]?; };
        set total += write_label[w, fields[i], i == 0 || options.alternate[]]?;
        set total += debug_value[w, items[i], options]?;
        if[options.alternate[]] { set total += error::map_core[w.write_str[",\n"]]?; };
    };
    if[items.len > 0 && !options.alternate[]] {
        set total += error::map_core[w.write_str[" }"]]?;
        return Ok[total];
    };
    set total += error::map_core[w.write_byte[125]]?;
    return Ok[total];
}

func write_struct[
    w: writer::writer,
    name: str,
    fields: noescape slice[str],
    items: noescape slice[any],
] return[i64!error::FormatError] {
    return write_struct_with_options[w, spec::debug_spec[], name, fields, items];
}

// Write a Debug set as {value, ...}.
func write_set_with_options[
    w: writer::writer,
    options: spec::FormatSpec,
    items: noescape slice[any],
] return[i64!error::FormatError] {
    mut total: i64 = 0;
    set total += error::map_core[w.write_byte[123]]?;
    if[options.alternate[] && items.len > 0] { set total += error::map_core[w.write_byte[10]]?; };
    mut i: i64 = 0;
    limit[i < (items.len as i64)][i += 1] {
        if[options.alternate[]] {
            set total += indent[w]?;
        } elif[i > 0] {
            set total += error::map_core[w.write_str[", "]]?;
        };
        set total += debug_value[w, items[i], options]?;
        if[options.alternate[]] { set total += error::map_core[w.write_str[",\n"]]?; };
    };
    set total += error::map_core[w.write_byte[125]]?;
    return Ok[total];
}

func write_set[w: writer::writer, items: noescape slice[any]] return[i64!error::FormatError] {
    return write_set_with_options[w, spec::debug_spec[], items];
}

// Write a Debug map as {key: value, ...}. Key/value slices must be parallel.
func write_map_with_options[
    w: writer::writer,
    options: spec::FormatSpec,
    keys: noescape slice[any],
    values: noescape slice[any],
] return[i64!error::FormatError] {
    if[keys.len != values.len] { return Err[error::FormatError.InvalidFormat]; };
    mut total: i64 = 0;
    set total += error::map_core[w.write_byte[123]]?;
    if[options.alternate[] && keys.len > 0] { set total += error::map_core[w.write_byte[10]]?; };
    mut i: i64 = 0;
    limit[i < (keys.len as i64)][i += 1] {
        if[options.alternate[]] {
            set total += indent[w]?;
        } elif[i > 0] {
            set total += error::map_core[w.write_str[", "]]?;
        };
        set total += debug_value[w, keys[i], options]?;
        set total += error::map_core[w.write_str[": "]]?;
        set total += debug_value[w, values[i], options]?;
        if[options.alternate[]] { set total += error::map_core[w.write_str[",\n"]]?; };
    };
    set total += error::map_core[w.write_byte[125]]?;
    return Ok[total];
}

func write_map[
    w: writer::writer,
    keys: noescape slice[any],
    values: noescape slice[any],
] return[i64!error::FormatError] {
    return write_map_with_options[w, spec::debug_spec[], keys, values];
}
