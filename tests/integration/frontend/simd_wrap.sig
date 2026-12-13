// +% -% *% wrap lane by lane; << >> by a splat count (book 2.2.3a).
// expect-out: -32768 32767 0 | 65534 2 | -2 1073741823 -4
use[std::io];
func main[] {
    expr a: array[i16, 4] = [32767, -32768, 0, 1];
    expr w = (a as simd[i16, 4]) +% 1;
    expr v = (a as simd[i16, 4]) -% 1;
    io::print[w[0], " ", v[1], " ", v[3], " | "];
    expr u: array[u16, 2] = [32767, 1];
    expr m = (u as simd[u16, 2]) *% 2;
    io::print[m[0], " ", m[1], " | "];
    expr s: array[i32, 3] = [-4, 2147483647, -8];
    expr sv = s as simd[i32, 3];
    expr r = sv >> 1;
    io::print[r[0], " ", r[1], " ", (sv << 1)[0] / 2, "\n"];
}
