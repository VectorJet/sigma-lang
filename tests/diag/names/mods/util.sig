// Imported by mathx: a module's own imports resolve next to it.
func clamp[v: i64, lo: i64, hi: i64] return[i64] {
    if[v < lo] { return lo; };
    if[v > hi] { return hi; };
    v
}
