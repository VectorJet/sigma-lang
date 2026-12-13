/*
 * std/crypto/error — the failures the crypto modules report.
 */

mode[functional];

errset CryptoError {
    // a tag, signature or password check did not match
    AuthenticationFailed;
    // a key, nonce, salt or parameter has the wrong length or range
    InvalidArgument;
    // the output buffer is too small
    BufferTooSmall;
    // the kernel random source failed
    RandomUnavailable;
    // a cost parameter would need more memory than the allocator gives
    OutOfMemory;
    // malformed encoded input (PHC string, key encoding)
    Malformed;
    // a low-order or otherwise unusable public key
    WeakKey;
}

func describe[e: CryptoError] return[str] {
    return match e {
        AuthenticationFailed => "authentication failed",
        InvalidArgument => "invalid argument",
        BufferTooSmall => "buffer too small",
        RandomUnavailable => "random source unavailable",
        OutOfMemory => "out of memory",
        Malformed => "malformed input",
        WeakKey => "weak key",
    };
}
