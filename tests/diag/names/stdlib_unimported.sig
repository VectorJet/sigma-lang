// An unimported standard library name names its module.
// expect-error: C020
// expect-diag: use[to_upper from std::core::strings]
func main[] return[i64] {
    return to_upper[65] as i64;
}
