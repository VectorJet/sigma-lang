// Element-wise vector and matrix math lowered to sigIL vec<T, N> (book
// 29.15): float + - * /, scalar * and /, checked integer + -, a matrix,
// lane counts that are not a register's width.
// expect-out: 6.5 9.0 -1.5 4.0 | 2.0 4.0 6.0 8.0 10.0 12.0 14.0 16.0 | 0.5 1.0 1.5 2.0
// expect-out: 101 -198 303 -396 501 | 4 4 4
// expect-out: 6.0 8.0 10.0 12.0 | 250 5 9
use[std::io];
func main[] {
    expr fa: array[f32, 8] = [1.5, 2.0, 0.5, 3.0, 4.0, 5.0, 6.0, 7.0];
    expr fb: array[f32, 8] = [5.0, 7.0, -2.0, 1.0, 0.5, 0.25, 8.0, 9.0];
    expr a = fa as vector[f32, 8];
    expr b = fb as vector[f32, 8];
    expr s = a + b;
    io::print[s[0], " ", s[1], " ", s[2], " ", s[3], " | "];
    expr ones: array[f64, 8] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];
    expr d = ones as vector[f64, 8];
    expr d2 = 2.0 * d;
    io::print[d2[0], " ", d2[1], " ", d2[2], " ", d2[3], " ", d2[4], " ", d2[5], " ", d2[6], " ", d2[7], " | "];
    expr h = d / 2.0;
    io::print[h[0], " ", h[1], " ", h[2], " ", h[3], "\n"];
    expr ia: array[i32, 5] = [1, 2, 3, 4, 1];
    expr ib: array[i32, 5] = [100, -200, 300, -400, 500];
    expr iv = (ia as vector[i32, 5]) + (ib as vector[i32, 5]);
    io::print[iv[0], " ", iv[1], " ", iv[2], " ", iv[3], " ", iv[4], " | "];
    expr dif = (ia as vector[i32, 5]) - (ia as vector[i32, 5]);
    expr three: array[i64, 3] = [9, 9, 9];
    expr five: array[i64, 3] = [5, 5, 5];
    expr k = (three as vector[i64, 3]) - (five as vector[i64, 3]);
    io::print[k[0], " ", k[1], " ", k[2] + dif[4], "\n"];
    expr ma: array[f64, 2, 2] = [[1.0, 2.0], [3.0, 4.0]];
    expr mb: array[f64, 2, 2] = [[5.0, 6.0], [7.0, 8.0]];
    expr m = (ma as matrix[f64, 2, 2]) + (mb as matrix[f64, 2, 2]);
    io::print[m[0, 0], " ", m[0, 1], " ", m[1, 0], " ", m[1, 1], " | "];
    expr ua: array[u8, 3] = [200, 2, 4];
    expr ub: array[u8, 3] = [50, 3, 5];
    expr u = (ua as vector[u8, 3]) + (ub as vector[u8, 3]);
    io::print[u[0], " ", u[1], " ", u[2], "\n"];
}
