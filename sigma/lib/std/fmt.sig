/*
 * std/fmt — format values into any io::writer.
 *
 * The implementation is deliberately writer-first: formatting does not
 * choose stdout, allocate a string, or depend on a particular I/O backend.
 * `format_to` accepts a format string and a slice of `any` values. The
 * implementation is split into parser, spec, value renderers, Debug builders,
 * custom callbacks, string views and an allocator-backed output buffer.
 */

mode[functional];

export use[FormatError, describe from std::fmt::error];
export use[format_to, format_to_named from std::fmt::format];
export use[formatf_to from std::fmt::printf];
export use[FormatSpec, default_spec, parse from std::fmt::spec];
export use[Cursor, cursor_new, ends_with, starts_with, utf8_len, utf8_prefix_bytes from std::fmt::view];
export use[
    write_list,
    write_list_with_options,
    write_map,
    write_map_with_options,
    write_set,
    write_set_with_options,
    write_struct,
    write_struct_with_options,
    write_tuple,
    write_tuple_with_options,
    from std::fmt::debug
];
export use[
    Buffer,
    buffer_new,
    buffer_writer,
    buffer_writer_at,
    cat,
    format_buffer,
    format_text,
    formatf_buffer,
    to_text,
    from std::fmt::buffer
];
export use[CustomValue, custom_value from std::fmt::custom];
export use[write_signed, write_unsigned from std::fmt::integer];
export use[NamedArg, named_arg from std::fmt::named];
export use[Pointer, pointer_from_raw from std::fmt::pointer];
export use[type_name from std::fmt::value];
export use[
    write_bool,
    write_char,
    write_f64,
    write_hex,
    write_i64,
    write_i64_padded,
    write_padded,
    write_str,
    write_u64,
    from std::io::format
];
