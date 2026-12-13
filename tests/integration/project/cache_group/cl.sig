foreign "C" {
    func labs[x: i64] return[i64];
}
#[unsafe_ffi]
export func absval[x: i64] return[i64] {
    return labs[x];
}
