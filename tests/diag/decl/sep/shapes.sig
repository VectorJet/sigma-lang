// An exported @decl block: its .sigi keeps the block, and the importer lowers it again.
@decl {
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
    Size is a store with 2 fields, w (a 64-bit float) and h (a 64-bit float).
    a number is even if it mod 2 is 0.
    helper is a function that takes nothing, and returns a signed 64-bit integer.
}
func helper[] return[i64] { return 1; }
export func make[] return[Size] { return Size[w = 2.0, h = 3.0]; }
