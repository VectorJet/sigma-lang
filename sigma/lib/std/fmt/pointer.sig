/*
 * std/fmt/pointer — an explicit pointer wrapper for `%p` / `{:p}`.
 *
 * Sigma deliberately does not reflect arbitrary generic pointer types. Wrap
 * one at the unsafe boundary; formatting then treats it as an opaque address.
 */

mode[functional];

store Pointer {
    mut address: i64;

    op raw_address[self: Pointer] return[i64] { return self.address; }
}

// unsafe: converting rawptr to an integer discards provenance and lifetime information; the caller owns that responsibility.
@unsafe func pointer_from_raw[p: rawptr] return[Pointer] {
    return Pointer[address = bitcast[p, i64]];
}
