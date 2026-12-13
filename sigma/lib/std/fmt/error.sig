// std/fmt/error — formatting errors shared by the parser, renderers and sinks.

mode[functional];

use[std::core::errors];

errset FormatError {
    InvalidFormat;
    InvalidSpecifier;
    MissingArgument;
    MissingNamedArgument;
    ExtraArgument;
    ArgumentIndex;
    UnsupportedType;
    LimitExceeded;
    Io;
    OutOfMemory;
}

func from_core[e: errors::CoreError] return[FormatError] {
    return match e {
        OutOfMemory => FormatError.OutOfMemory,
        _ => FormatError.Io,
    };
}

// an I/O result with its error mapped to a FormatError
func map_core[r: i64!errors::CoreError] return[i64!FormatError] {
    match r {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[from_core[e]]; },
    };
}

func describe[e: FormatError] return[str] {
    return match e {
        InvalidFormat => "invalid format string",
        InvalidSpecifier => "invalid format specifier",
        MissingArgument => "missing format argument",
        MissingNamedArgument => "missing named format argument",
        ExtraArgument => "extra format argument",
        ArgumentIndex => "invalid format argument index",
        UnsupportedType => "type does not support this format",
        LimitExceeded => "format width or precision limit exceeded",
        Io => "format output failed",
        OutOfMemory => "format allocation failed",
    };
}
