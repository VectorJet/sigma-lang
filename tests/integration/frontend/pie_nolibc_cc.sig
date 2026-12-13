// pie_nolibc.sig linked by the target gcc (--linker=cc, GNU ld), so sigil's
// objects stay valid for other linkers (rv64: GOT relocations keep their
// symbol). A static PIE without the C library: the kernel loads it
// at a random base, __sigma_tls_init relocates it (PT_PHDR gives the bias,
// PT_DYNAMIC the RELATIVE relocations) and maps its thread-local storage, so
// pointers stored in data (a string table, a function pointer, a closure)
// and thread-local cells all work.
// flags: --pie --no-libc --linker=cc
// expect-out: alpha beta gamma | twice 42 | add 7 | caller ok
use[std::io];
const NAMES: array[str, 3] = ["alpha", "beta", "gamma"];
func twice[x: i64] return[i64] { return x * 2; }
#[track_caller]
func where_am_i[] return[bool] { return true; }
func main[] {
    over[i = 0 until 3] { io::print[NAMES[i]]; if[i < 2] { io::print[" "]; }; };
    expr f: func[i64] return[i64] = twice;
    io::print[" | twice ", f[21]];
    expr k: i64 = 4;
    expr g = closure[value[k]][x: i64] return[i64] { return x + k; };
    io::print[" | add ", g[3]];
    if[where_am_i[]] { io::print[" | caller ok\n"]; };
}
