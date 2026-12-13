// volatile_load / volatile_store (hardware registers): every access is kept.
// expect-out: 9 7
use[std::io];
func main[] {
    mut r: u32 = 0;
    mut h: u16 = 0;
    @unsafe {
        expr p = addr[r];
        expr q = addr[h];
        volatile_store[p, 1];
        volatile_store[p, 2];
        expr a = volatile_load[p];
        expr b = volatile_load[p];
        volatile_store[q, 7];
        expr c = volatile_load[q];
        io::print[a + b + 5, " ", c];
    };
    io::print["\n"];
}
