// libsig fmt: runtime format strings over an arbitrary writer.
// expect-out: ok
// flags: -C internals
use[std::fmt];
use[std::io::writer];
use[std::core::errors];
use[std::core::strings];
use[std::alloc::heap];
use[failing from std::alloc::allocator];

store Point {
    mut x: i64;
    mut y: i64;
}

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic[msg];
    };
}

func format_ok[r: i64!fmt::FormatError] return[i64] {
    match r {
        Ok[n] => { return n; },
        Err[e] => {
            io::print["format error: ", fmt::describe[e], "\n"];
            panic[fmt::describe[e]];
        },
    };
    return 0 - 1;
}

func parse_ok[r: fmt::FormatSpec!fmt::FormatError] return[fmt::FormatSpec] {
    match r {
        Ok[v] => { return v; },
        Err[e] => {
            io::print["spec error: ", fmt::describe[e], "\n"];
            panic["spec parse failed"];
        },
    };
    return fmt::default_spec[];
}

func append_ok[r: i64!heap::AllocError] return[i64] {
    match r {
        Ok[n] => { return n; },
        Err[e] => { panic["buffer append failed"]; },
    };
    return 0 - 1;
}

func buffer_result[r: fmt::Buffer!fmt::FormatError] return[fmt::Buffer] {
    match r {
        Ok[v] => { return v; },
        Err[e] => { panic[fmt::describe[e]]; },
    };
    return fmt::buffer_new[heap::default_allocator[]];
}

func point_format[context: i64, w: writer::writer, options: fmt::FormatSpec] return[i64!fmt::FormatError] {
    @unsafe {
        expr point = bitcast[context, ptr[Point]];
        mut parts: array[any, 2] = [point.x, point.y];
        return fmt::format_to[w, "Point({}, {})", parts[..]];
    };
}

@unsafe func main[] {
    mut buf: array[u8, 256];
    mut sink = writer::sink_new[bitcast[addr[buf[0]], i64], 256];
    expr sinkp = addr[sink];
    expr w = writer::sink_writer[bitcast[sinkp, i64]];

    expr name: str = "sigma";
    expr signed: i64 = 0 - 42;
    expr unsigned: u64 = 255;
    expr flag: bool = true;
    expr glyph: char = 'λ';
    expr real: f64 = 3.14159;
    expr single_real: f32 = 3.5;
    expr wide_signed: i128 = 123456789012345678901234567890 as i128;
    expr wide_unsigned: u128 = 340282366920938463463374607431768211455 as u128;
    expr narrow: i32 = 0 - 17;
    mut args: array[any, 8] = [name, signed, unsigned, unsigned, flag, glyph, real, narrow];

    match fmt::format_to[w, "{:s}|{:d}|{:x}|{:X}|{}|{}|{:f}|{:d}|{{ok}}", args[..]] {
        Ok[n] => { check[n == 41, "written byte count"]; },
        Err[e] => { check[false, "formatting failed"]; },
    };
    check[strings::equal[sinkp.text[], "sigma|-42|ff|FF|true|λ|3.141590|-17|{ok}"], "format output"];

    mut wide_args: array[any, 2] = [wide_signed, wide_unsigned];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{} {:#x}", wide_args[..]]];
    check[strings::equal[sinkp.text[], "123456789012345678901234567890 0xffffffffffffffffffffffffffffffff"], "128-bit integer formatting"];
    mut f32_args: array[any, 1] = [single_real];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:.1f}", f32_args[..]]];
    check[strings::equal[sinkp.text[], "3.5"], "f32 formatting"];

    // An unmatched closing brace and a malformed specifier are diagnosed.
    mut empty: array[any, 0];
    match fmt::format_to[w, "bad }", empty[..]] {
        Ok[n] => { check[false, "unmatched brace accepted"]; },
        Err[e] => { match e { InvalidFormat => {}, _ => { check[false, "invalid format error"]; }, }; },
    };
    match fmt::format_to[w, "{:z}", args[..]] {
        Ok[n] => { check[false, "unknown specifier accepted"]; },
        Err[e] => { match e { InvalidSpecifier => {}, _ => { check[false, "invalid specifier error"]; }, }; },
    };
    match fmt::format_to[w, "{} {} {} {} {} {} {} {} {}", args[..]] {
        Ok[n] => { check[false, "missing argument accepted"]; },
        Err[e] => { match e { MissingArgument => {}, _ => { check[false, "missing argument error"]; }, }; },
    };
    match fmt::format_to[w, "{}", args[..]] {
        Ok[n] => { check[false, "extra arguments accepted"]; },
        Err[e] => { match e { ExtraArgument => {}, _ => { check[false, "extra arguments error"]; }, }; },
    };

    // Go-style integer flags composed with Rust-style brace fields.
    mut number_args: array[any, 1] = [signed];
    expr zero_spec = parse_ok[fmt::parse["08d"]];
    check[zero_spec.zero_pad[], "zero flag parsing"];
    check[zero_spec.width[] == 8, "width parsing"];
    check[zero_spec.verb[] == 100, "verb parsing"];
    expr sign_zero_spec = parse_ok[fmt::parse["+08d"]];
    check[sign_zero_spec.zero_pad[] && sign_zero_spec.width[] == 8 && sign_zero_spec.sign[] == 1, "sign zero spec parsing"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:08d}", number_args[..]]];
    check[strings::equal[sinkp.text[], "-0000042"], "sign-aware zero padding"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:_=+8d}", number_args[..]]];
    check[strings::equal[sinkp.text[], "-_____42"], "Rust sign-aware fill alignment"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:+d}", number_args[..]]];
    check[strings::equal[sinkp.text[], "-42"], "explicit sign on negative"];

    expr positive: i64 = 42;
    set number_args[0] = positive;
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:+d}", number_args[..]]];
    check[strings::equal[sinkp.text[], "+42"], "explicit positive sign"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:.5d}", number_args[..]]];
    check[strings::equal[sinkp.text[], "00042"], "integer precision"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:c}", number_args[..]]];
    check[strings::equal[sinkp.text[], "*"], "integer character presentation"];

    // Rust-style fill, alignment and precision use Unicode scalar counts.
    mut text_args: array[any, 1] = [name];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:>8s}", text_args[..]]];
    check[strings::equal[sinkp.text[], "   sigma"], "right alignment"];
    sinkp.clear[];
    mut cat_args: array[any, 1] = ["cat"];
    format_ok[fmt::format_to[w, "{:*^7s}", cat_args[..]]];
    check[strings::equal[sinkp.text[], "**cat**"], "fill and center alignment"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:·^7s}", cat_args[..]]];
    check[strings::equal[sinkp.text[], "··cat··"], "Unicode fill alignment"];
    sinkp.clear[];
    mut unicode_args: array[any, 1] = ["λx!"];
    format_ok[fmt::format_to[w, "{:.2s}", unicode_args[..]]];
    check[strings::equal[sinkp.text[], "λx"], "UTF-8 precision"];
    mut hex_text_args: array[any, 1] = ["ab"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:x}", hex_text_args[..]]];
    check[strings::equal[sinkp.text[], "6162"], "string byte hex"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:#08X}", hex_text_args[..]]];
    check[strings::equal[sinkp.text[], "0X006162"], "string alternate hex and zero width"];

    // Alternate prefixes and additional integer radices.
    mut radix_args: array[any, 1] = [unsigned];
    sinkp.clear[];
    mut radix_values: array[any, 3] = [unsigned, unsigned, unsigned];
    format_ok[fmt::format_to[w, "{:#x} {:#o} {:#b}", radix_values[..]]];
    check[strings::equal[sinkp.text[], "0xff 0o377 0b11111111"], "alternate integer prefixes"];

    // Debug strings escape delimiters and control bytes; explicit indices
    // allow argument reordering without consuming the implicit cursor.
    sinkp.clear[];
    mut indexed_values: array[any, 2] = [name, flag];
    format_ok[fmt::format_to[w, "{1} {0}", indexed_values[..]]];
    check[strings::equal[sinkp.text[], "true sigma"], "positional arguments"];
    sinkp.clear[];
    mut debug_values: array[any, 1] = ["a\\b\"c\n"];
    format_ok[fmt::format_to[w, "{:?}", debug_values[..]]];
    check[strings::equal[sinkp.text[], "\"a\\\\b\\\"c\\n\""], "debug string escaping"];

    mut float_values: array[any, 1] = [real];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:e}", float_values[..]]];
    check[strings::equal[sinkp.text[], "3.141590e+00"], "lower exponential float"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:0=+8.1f}", float_values[..]]];
    check[strings::equal[sinkp.text[], "+00003.1"], "Rust sign-aware float alignment"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:E}", float_values[..]]];
    check[strings::equal[sinkp.text[], "3.141590E+00"], "upper exponential float"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:g}", float_values[..]]];
    check[strings::equal[sinkp.text[], "3.14159"], "general float strips zeroes"];
    expr precise_real: f64 = 3.1415926535;
    set float_values[0] = precise_real;
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:g}", float_values[..]]];
    check[strings::equal[sinkp.text[], "3.14159265"], "general float default precision"];
    set float_values[0] = real;
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:.3g}", float_values[..]]];
    check[strings::equal[sinkp.text[], "3.14"], "general float significant digits"];
    expr tiny_real: f64 = 0.00001234;
    set float_values[0] = tiny_real;
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:g}", float_values[..]]];
    check[strings::equal[sinkp.text[], "1.234e-05"], "general float exponential threshold"];

    // Dynamic width and precision consume integer arguments before the value.
    mut dynamic_args: array[any, 2] = [8 as i64, signed];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:*d}", dynamic_args[..]]];
    check[strings::equal[sinkp.text[], "     -42"], "dynamic width"];
    set dynamic_args[0] = (0 - 8) as i64;
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:*d}", dynamic_args[..]]];
    check[strings::equal[sinkp.text[], "-42     "], "negative dynamic width"];
    mut dynamic_precision_args: array[any, 2] = [5 as i64, positive];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:.*d}", dynamic_precision_args[..]]];
    check[strings::equal[sinkp.text[], "00042"], "dynamic precision"];

    // Named fields are resolved separately and never consume positional args.
    mut named_entries: array[fmt::NamedArg, 2] = [
        fmt::named_arg["name", name],
        fmt::named_arg["version", positive]
    ];
    mut no_positional: array[any, 0];
    sinkp.clear[];
    format_ok[fmt::format_to_named[w, "{name} v{version:04d}", no_positional[..], named_entries[..]]];
    check[strings::equal[sinkp.text[], "sigma v0042"], "named arguments"];
    mut rust_dynamic: array[any, 2] = ["cat", 8 as i64];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{0:>1$s}", rust_dynamic[..]]];
    check[strings::equal[sinkp.text[], "     cat"], "Rust positional dynamic width"];
    mut rust_dynamic_precision: array[any, 2] = ["abcdef", 3 as i64];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{0:.1$s}", rust_dynamic_precision[..]]];
    check[strings::equal[sinkp.text[], "abc"], "Rust positional dynamic precision"];
    mut named_dynamic_entries: array[fmt::NamedArg, 3] = [
        fmt::named_arg["name", name],
        fmt::named_arg["version", positive],
        fmt::named_arg["width", 9 as i64]
    ];
    sinkp.clear[];
    format_ok[fmt::format_to_named[w, "{name:>width$s}", no_positional[..], named_dynamic_entries[..]]];
    check[strings::equal[sinkp.text[], "    sigma"], "Rust named dynamic width"];
    sinkp.clear[];
    match fmt::format_to_named[w, "{missing}", no_positional[..], named_entries[..]] {
        Ok[n] => { check[false, "missing named argument accepted"]; },
        Err[e] => { match e { MissingNamedArgument => {}, _ => { check[false, "missing named argument error"]; }, }; },
    };

    // Go-style percent formatting is a separate frontend over the same
    // FormatSpec/value renderers.
    mut printf_args: array[any, 3] = [name, signed, unsigned];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "name=%s value=%+08d hex=%#x %%", printf_args[..]]];
    if[!strings::equal[sinkp.text[], "name=sigma value=-0000042 hex=0xff %"]] { panic[sinkp.text[]]; };
    mut printf_dynamic: array[any, 2] = [8 as i64, signed];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%*d", printf_dynamic[..]]];
    check[strings::equal[sinkp.text[], "     -42"], "printf dynamic width"];
    mut printf_precision: array[any, 2] = [2 as i64, real];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%.*f", printf_precision[..]]];
    check[strings::equal[sinkp.text[], "3.14"], "printf dynamic precision"];
    mut printf_indexed_dynamic: array[any, 3] = [real, 2 as i64, 8 as i64];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%[3]*.[2]*[1]f", printf_indexed_dynamic[..]]];
    check[strings::equal[sinkp.text[], "    3.14"], "printf indexed dynamic width and precision"];
    mut printf_float_args: array[any, 3] = [real, real, real];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%b %x %X", printf_float_args[..]]];
    check[strings::equal[sinkp.text[], "7074231776675438p-51 0x1.921f9f01b866ep+01 0X1.921F9F01B866EP+01"], "printf binary and hexadecimal floats"];
    mut printf_hex_precision: array[any, 1] = [real];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%.2x", printf_hex_precision[..]]];
    check[strings::equal[sinkp.text[], "0x1.92p+01"], "printf hexadecimal float precision"];
    expr zero_real: f64 = 0.0;
    set printf_hex_precision[0] = zero_real;
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%x", printf_hex_precision[..]]];
    check[strings::equal[sinkp.text[], "0x0p+00"], "printf hexadecimal float zero"];
    expr carry_real: f64 = 1.75;
    set printf_hex_precision[0] = carry_real;
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%.0x", printf_hex_precision[..]]];
    check[strings::equal[sinkp.text[], "0x2p+01"], "printf hexadecimal float rounding carry"];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%[2]d", printf_args[..]]];
    check[strings::equal[sinkp.text[], "-42"], "printf positional index"];
    mut printf_quotes: array[any, 2] = [name, flag];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%q %t", printf_quotes[..]]];
    check[strings::equal[sinkp.text[], "\"sigma\" true"], "printf quote and bool verbs"];
    mut printf_rune_quote: array[any, 1] = [65 as i64];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%q", printf_rune_quote[..]]];
    check[strings::equal[sinkp.text[], "'A'"], "printf quoted integer rune"];
    mut printf_char_hex: array[any, 1] = [glyph];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%x", printf_char_hex[..]]];
    check[strings::equal[sinkp.text[], "3bb"], "printf char hexadecimal"];
    mut printf_type_args: array[any, 1] = [name];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%T", printf_type_args[..]]];
    check[strings::equal[sinkp.text[], "str"], "printf type verb"];
    mut printf_rune: array[any, 1] = [955 as i64];
    mut printf_char_values: array[any, 2] = [glyph, printf_rune[0]];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%c %U", printf_char_values[..]]];
    check[strings::starts_with[sinkp.text[], "λ U+03BB"], "printf char and unicode verbs"];
    sinkp.clear[];
    format_ok[fmt::formatf_to[w, "%#U", printf_rune[..]]];
    check[strings::equal[sinkp.text[], "U+03BB 'λ'"], "printf alternate unicode verb"];
    sinkp.clear[];
    mut bool_debug_args: array[any, 1] = [flag];
    format_ok[fmt::format_to[w, "{:?}", bool_debug_args[..]]];
    check[strings::equal[sinkp.text[], "true"], "debug boolean"];

    // Rust-like compositional Debug helpers.
    mut debug_items: array[any, 3] = [name, signed, flag];
    sinkp.clear[];
    format_ok[fmt::write_list[w, debug_items[..]]];
    check[strings::equal[sinkp.text[], "[\"sigma\", -42, true]"], "debug list"];
    sinkp.clear[];
    format_ok[fmt::write_tuple[w, "", debug_items[..]]];
    check[strings::equal[sinkp.text[], "(\"sigma\", -42, true)"], "debug tuple"];
    mut names: array[str, 2] = ["x", "name"];
    mut field_values: array[any, 2] = [positive, name];
    sinkp.clear[];
    format_ok[fmt::write_struct[w, "Point", names[..], field_values[..]]];
    check[strings::equal[sinkp.text[], "Point { x: 42, name: \"sigma\" }"], "debug struct"];
    mut set_items: array[any, 2] = [name, signed];
    sinkp.clear[];
    format_ok[fmt::write_set[w, set_items[..]]];
    check[strings::equal[sinkp.text[], "{\"sigma\", -42}"], "debug set"];
    mut map_keys: array[any, 2] = [name, "enabled"];
    mut map_values: array[any, 2] = [positive, flag];
    sinkp.clear[];
    format_ok[fmt::write_map[w, map_keys[..], map_values[..]]];
    check[strings::equal[sinkp.text[], "{\"sigma\": 42, \"enabled\": true}"], "debug map"];
    expr pretty_spec = parse_ok[fmt::parse["#?"]];
    sinkp.clear[];
    format_ok[fmt::write_list_with_options[w, pretty_spec, debug_items[..]]];
    check[strings::equal[sinkp.text[], "[\n    \"sigma\",\n    -42,\n    true,\n]"], "pretty debug list"];
    mut one_debug_item: array[any, 1] = [name];
    sinkp.clear[];
    format_ok[fmt::write_tuple_with_options[w, pretty_spec, "", one_debug_item[..]]];
    check[strings::equal[sinkp.text[], "(\n    \"sigma\",\n)"], "pretty one-element debug tuple"];
    sinkp.clear[];
    format_ok[fmt::write_struct_with_options[w, pretty_spec, "Point", names[..], field_values[..]]];
    check[strings::equal[sinkp.text[], "Point {\n    x: 42,\n    name: \"sigma\",\n}"], "pretty debug struct"];
    sinkp.clear[];
    format_ok[fmt::write_map_with_options[w, pretty_spec, map_keys[..], map_values[..]]];
    check[strings::equal[sinkp.text[], "{\n    \"sigma\": 42,\n    \"enabled\": true,\n}"], "pretty debug map"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:x?}", number_args[..]]];
    check[strings::equal[sinkp.text[], "2a"], "debug lower hex"];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:X?}", number_args[..]]];
    check[strings::equal[sinkp.text[], "2A"], "debug upper hex"];

    // A custom type supplies its own formatter callback, in the spirit of
    // Go's fmt.Formatter and Rust's Display / Debug traits.
    mut point = Point[x = 3, y = 4];
    expr custom = fmt::custom_value[bitcast[addr[point], i64], point_format];
    mut custom_args: array[any, 1] = [custom];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:?}", custom_args[..]]];
    check[strings::equal[sinkp.text[], "Point(3, 4)"], "custom formatter"];

    // Pointer formatting is explicit for opaque raw pointers. The wrapper
    // carries only an integer address and does not claim to own the pointee.
    expr raw_pointer = bitcast[addr[positive], rawptr];
    expr pointer_value = fmt::pointer_from_raw[raw_pointer];
    mut pointer_args: array[any, 1] = [pointer_value];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{:p}", pointer_args[..]]];
    check[strings::starts_with[sinkp.text[], "0x"] && sinkp.text[].len > 2, "pointer hexadecimal output"];

    // An explicit Go-style positional index moves the implicit cursor to the
    // argument immediately after the indexed one.
    mut mixed_indices: array[any, 3] = [name, flag, signed];
    sinkp.clear[];
    format_ok[fmt::format_to[w, "{1} {}", mixed_indices[..]]];
    check[strings::equal[sinkp.text[], "true -42"], "indexed then implicit argument"];

    // Nob.h-inspired string builder ergonomics, but with an explicit Sigma
    // allocator and no process-global temporary storage.
    mut formatted = fmt::buffer_new[heap::default_allocator[]];
    mut buffered_args: array[any, 1] = [positive];
    format_ok[formatted.format["value={:04d}", buffered_args[..]]];
    expr mark = formatted.checkpoint[];
    append_ok[formatted.append[" discarded"]];
    check[formatted.count[] > mark, "buffer append count"];
    check[formatted.rewind[mark], "buffer rewind"];
    check[formatted.count[] == mark, "buffer checkpoint restored"];
    @unsafe {
        check[strings::equal[formatted.text[], "value=0042"], "buffer writer output"];
    };
    formatted.release[];

    mut sprintf_args: array[any, 2] = [name, positive];
    mut sprintf_result = buffer_result[fmt::format_buffer[heap::default_allocator[], "{}={:d}", sprintf_args[..]]];
    expr sprintf_ptr = addr[sprintf_result];
    @unsafe {
        check[strings::equal[sprintf_ptr.text[], "sigma=42"], "format buffer convenience"];
    };
    sprintf_ptr.release[];
    mut printf_buffer = buffer_result[fmt::formatf_buffer[heap::default_allocator[], "%s:%04d", sprintf_args[..]]];
    expr printf_buffer_ptr = addr[printf_buffer];
    @unsafe {
        check[strings::equal[printf_buffer_ptr.text[], "sigma:0042"], "printf buffer convenience"];
    };
    printf_buffer_ptr.release[];

    // The buffer retains allocator failure as FormatError.OutOfMemory.
    expr no_memory = failing[];
    mut doomed = fmt::buffer_new[no_memory];
    expr doomed_ptr = addr[doomed];
    match doomed_ptr.format["this allocation must fail", empty[..]] {
        Ok[n] => { check[false, "failing allocator unexpectedly succeeded"]; },
        Err[e] => { match e { OutOfMemory => {}, _ => { check[false, "buffer OOM mapping"]; }, }; },
    };
    doomed_ptr.release[];

    // Values outside the primitive formatter set are rejected explicitly.
    mut arbitrary: array[i64, 1] = [7];
    mut arbitrary_args: array[any, 1] = [arbitrary];
    match fmt::format_to[w, "{}", arbitrary_args[..]] {
        Ok[n] => { check[false, "unsupported type accepted"]; },
        Err[e] => { match e { UnsupportedType => {}, _ => { check[false, "unsupported type error"]; }, }; },
    };

    // A failing destination is surfaced as FormatError.Io.
    mut tiny_buf: array[u8, 2];
    mut tiny_sink = writer::sink_new[bitcast[addr[tiny_buf[0]], i64], 2];
    expr tinyw = writer::sink_writer[bitcast[addr[tiny_sink], i64]];
    match fmt::format_to[tinyw, "overflow", empty[..]] {
        Ok[n] => { check[false, "short writer accepted full text"]; },
        Err[e] => { match e { Io => {}, _ => { check[false, "writer error mapping"]; }, }; },
    };

    io::print["ok\n"];
}
