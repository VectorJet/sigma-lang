/*
 * std/zork/nouns — what Zork calls each built-in type in a sentence (book 23.21)
 *
 *   @zork noun[TYPE, NOUN, GLOSS, plural];
 *
 *   TYPE   the type as messages spell it. The most specific entry wins: the
 *          whole type ("mut slice[u8]"), then its head ("mut slice" for any
 *          mut slice), then, for a path, its last segment ("Map").
 *   NOUN   the noun phrase, without an article: Zork adds "a" or "an"
 *   GLOSS  what the type is like, for "..., which is GLOSS" ("" for none)
 *   plural the noun is plural ("bytes"): verbs written {&be@actual} agree
 *
 * Templates read these as {expected:noun}, {actual:noun}, {actual:gloss}.
 * A library names its own types the same way, next to the type:
 *
 *   @zork noun["Map", "map", "a table from keys to values"];
 *
 * Checked by tools/zork/checkreg.sigs.
 */

mode[functional];

@zork noun["str", "string", "read-only text"];
@zork noun["cstr", "C string", "a pointer to bytes ending in a zero"];
@zork noun["bool", "boolean", ""];
@zork noun["char", "character", ""];
@zork noun["i8", "signed 8-bit integer", ""];
@zork noun["i16", "signed 16-bit integer", ""];
@zork noun["i32", "signed 32-bit integer", ""];
@zork noun["i64", "signed 64-bit integer", ""];
@zork noun["u8", "byte", "an unsigned 8-bit integer"];
@zork noun["u16", "unsigned 16-bit integer", ""];
@zork noun["u32", "unsigned 32-bit integer", ""];
@zork noun["u64", "unsigned 64-bit integer", ""];
@zork noun["isize", "signed pointer-size integer", ""];
@zork noun["usize", "unsigned pointer-size integer", ""];
@zork noun["f32", "32-bit float", ""];
@zork noun["f64", "64-bit float", ""];
@zork noun["integer literal", "integer literal", ""];
@zork noun["float literal", "float literal", ""];
@zork noun["null", "null", ""];
@zork noun["void", "value-less result", "nothing a caller can use"];
@zork noun["rawptr", "raw pointer", "an address with no type"];
@zork noun["ptr", "pointer", ""];
@zork noun["slice[u8]", "byte slice", "a read-only view of bytes"];
@zork noun["slice", "slice", "a read-only view of elements"];
@zork noun["mut slice[u8]", "mutable byte slice", "a view of bytes that can be written"];
@zork noun["mut slice", "mutable slice", "a view of elements that can be written"];
@zork noun["array", "fixed-size array", ""];
@zork noun["list", "list", ""];
@zork noun["func", "function", ""];
@zork noun["closure", "closure", ""];
@zork noun["any", "any value", ""];
@zork noun["type", "type", "a name for values, not a value"];
@zork noun["namespace", "namespace", "a name for a module, not a value"];
