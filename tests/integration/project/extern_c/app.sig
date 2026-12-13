foreign "C" {
    func labs[x: i64] return[i64];
}
#[unsafe_ffi]
func main[] return[i64] {
    return labs[0 - 21];
}
