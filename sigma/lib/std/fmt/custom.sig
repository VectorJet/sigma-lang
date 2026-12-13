/*
 * std/fmt/custom — explicit custom-format adapter.
 *
 * This is Sigma's equivalent of Go's fmt.Formatter and Rust's Display/Debug
 * traits. A custom value carries a context address and one callback. The
 * callback receives the writer and parsed FormatSpec, so it can choose how
 * to interpret display/debug/alternate/width/precision options.
 *
 * The context must outlive the CustomValue and the formatting call.
 */

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::io::writer];

store CustomValue {
    mut context:   i64;
    mut format_fn: func[i64, writer::writer, spec::FormatSpec] return[i64!error::FormatError];

    op write[self: CustomValue, w: writer::writer, options: spec::FormatSpec] return[i64!error::FormatError] {
        return self.format_fn[self.context, w, options];
    }
}

private func unsupported[context: i64, w: writer::writer, options: spec::FormatSpec] return[i64!error::FormatError] {
    return Err[error::FormatError.UnsupportedType];
}

func custom_value[
    context: i64,
    format_fn: func[i64, writer::writer, spec::FormatSpec] return[i64!error::FormatError],
] return[CustomValue] {
    return CustomValue[context = context, format_fn = format_fn];
}

// A probe value used by the erased formatter to identify CustomValue without
// depending on the layout of a user-defined type.
func custom_probe[] return[CustomValue] {
    return CustomValue[context = 0, format_fn = unsupported];
}
