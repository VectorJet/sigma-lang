// Machine vectors (book 2.2.3a): simd[T, N] operators with simd and scalar
// operands, compares into mask[N], select / any / all / shuffle, mask
// operators, lane reads and writes, conversions with arrays and vectors.
// expect-out: 6.5 9.0 -1.5 4.0 | 3.0 4.0 1.0 6.0
// expect-out: 11 22 33 44 55 66 77 88 | 1 0 3 0 | true false
// expect-out: 9 1 7 5 | 3 -4 | 2147483647 0
// expect-out: true true true | 40 0 | 250 51
use[std::io];
func clamp_add[a: simd[i32, 8], b: simd[i32, 8], hi: i32] return[simd[i32, 8]] {
    expr s = a +% b;
    return select[s > hi, hi, s];
}
func main[] {
    expr fa: array[f32, 4] = [1.5, 2.0, 0.5, 3.0];
    expr fb: array[f32, 4] = [5.0, 7.0, -2.0, 1.0];
    expr a = fa as simd[f32, 4];
    expr b = fb as simd[f32, 4];
    expr s = a + b;
    io::print[s[0], " ", s[1], " ", s[2], " ", s[3], " | "];
    expr t = a * 2.0;
    io::print[t[0], " ", t[1], " ", t[2] * 2.0 - 1.0, " ", t[3], "\n"];
    expr ia: array[i32, 8] = [1, 2, 3, 4, 5, 6, 7, 8];
    expr iv = ia as simd[i32, 8];
    expr x = iv * 11;
    io::print[x[0], " ", x[1], " ", x[2], " ", x[3], " ", x[4], " ", x[5], " ", x[6], " ", x[7], " | "];
    expr odd = (iv & 1) == 1;
    expr even = ~odd;
    expr pick = select[odd, iv, 0];
    expr whole = any[odd & even] == false && all[odd | even];
    io::print[pick[0], " ", pick[1], " ", pick[2], " ", pick[3], " | ", whole, " ", all[iv > 3], "\n"];
    expr sh = shuffle[iv, x, [8, 0, 6, 4]];
    io::print[sh[0] - 2, " ", sh[1], " ", sh[2], " ", sh[3], " | "];
    expr na: array[i64, 2] = [7, -8];
    expr nb: array[i64, 2] = [4, -4];
    expr nv = (na as simd[i64, 2]) - (nb as simd[i64, 2]);
    io::print[nv[0], " ", nv[1], " | "];
    expr big: array[i32, 8] = [2147483600, 0, 0, 0, 0, 0, 0, 0];
    expr cl = clamp_add[big as simd[i32, 8], iv * 0 + 47, 2147483647];
    io::print[cl[0], " ", cl[1] - 47, "\n"];
    mut m: simd[u8, 3] = [200, 3, 0] as simd[u8, 3];
    set m[2] = 1;
    expr ge = m >= 1;
    io::print[ge[0], " ", ge[1], " ", ge[2], " | "];
    expr dv: array[i16, 2] = [400, 0];
    expr d = (dv as simd[i16, 2]) / 10;
    io::print[d[0], " ", d[1], " | "];
    expr back = (m + 50) as array[u8, 3];
    io::print[back[0], " ", back[2], "\n"];
}
