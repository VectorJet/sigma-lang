/*
 * std/comp/error — failures shared by the compression codecs.
 */

mode[functional];

errset CompError {
    // the caller-owned destination (or scratch area) cannot hold the result
    OutputTooSmall;
    // the input ended in the middle of a field or block
    Truncated;
    // the input is structurally invalid or contains an impossible reference
    CorruptData;
    // a checksum or content digest did not match
    BadChecksum;
    // a wire-format version or feature is not supported by this decoder
    UnsupportedVersion;
    // a declared history window exceeds the codec's supported bound
    WindowTooLarge;
    // a required preset dictionary is absent or does not match
    InvalidDictionary;
    // a typed transform graph is malformed or cannot be interpreted
    InvalidGraph;
    // caller-provided scratch storage is smaller than the documented minimum
    ScratchTooSmall;
    // an underlying std::io reader or writer failed
    Io;
}

func describe[e: CompError] return[str] {
    return match e {
        OutputTooSmall => "output too small",
        Truncated => "truncated input",
        CorruptData => "corrupt data",
        BadChecksum => "checksum mismatch",
        UnsupportedVersion => "unsupported version or feature",
        WindowTooLarge => "window too large",
        InvalidDictionary => "invalid or missing dictionary",
        InvalidGraph => "invalid transform graph",
        ScratchTooSmall => "scratch buffer too small",
        Io => "underlying I/O error",
    };
}
