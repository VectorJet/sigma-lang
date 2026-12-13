// std/c_abi (book 25.5.11): C functions called through pointers with a
// slice[any] of arguments (integers of several widths, doubles, a str's
// data). The functions come from an internc block, so no library loads.
// expect-out: 106 4.5 3 -5
// flags: -C internals
use[std::io];
use[std::platform::ffi::c_abi];
internc {
    long add3(long a, int b, unsigned char c) { return a + b + c; }
    double mix(long a, double x, long b, double y) { return a * x + b * y; }
    long len_of(const char *s) { long n = 0; while (s[n] != 0) n++; return n; }
    long neg(short v) { return -v; }
    void *addr_add3(void) { return (void *)add3; }
    void *addr_mix(void) { return (void *)mix; }
    void *addr_len_of(void) { return (void *)len_of; }
    void *addr_neg(void) { return (void *)neg; }
}
@unsafe func main[] {
    expr a: i64 = 100;
    expr b: i32 = 5;
    expr c: u8 = 1;
    expr three: array[any, 3] = [a, b, c];
    io::print[c_abi::call_c_i64[addr_add3[], three], " "];
    expr k: i64 = 3;
    expr x: f64 = 0.5;
    expr j: i64 = 2;
    expr y: f64 = 1.5;
    expr four: array[any, 4] = [k, x, j, y];
    io::print[c_abi::call_c_f64[addr_mix[], four], " "];
    expr s: cstr = "abc";
    expr one: array[any, 1] = [s];
    io::print[c_abi::call_c_i64[addr_len_of[], one], " "];
    expr v: i16 = 5;
    expr neg_arg: array[any, 1] = [v];
    io::print[c_abi::call_c_i64[addr_neg[], neg_arg], "\n"];
}
