// Mathematical types (book 2.2.3) and multidimensional arrays (2.2.2):
// vector and matrix arithmetic, dot / cross / norm / transpose, a tensor,
// explicit conversion from arrays, row-major array[T, R, C].
// expect-out: 5 7 9 | 2 4 6 | 32 | -3 6 -3
// expect-out: 19 22 43 50 | 17 39 | 1 3 2 4
// expect-out: true 18 | 8 10 12
// expect-out: 9 48
use[std::io];
func show3[v: vector[i64, 3]] {
    io::print[v[0], " ", v[1], " ", v[2]];
}
func main[] {
    expr arr3: array[i64, 3] = [1, 2, 3];
    expr a = arr3 as vector[i64, 3];
    expr b2: array[i64, 3] = [4, 5, 6];
    expr b = b2 as vector[i64, 3];
    show3[a + b];
    io::print[" | "];
    show3[a * 2];
    io::print[" | ", dot[a, b], " | "];
    show3[cross[a, b]];
    io::print["\n"];
    expr ma: array[i64, 2, 2] = [[1, 2], [3, 4]];
    expr mb: array[i64, 2, 2] = [[5, 6], [7, 8]];
    expr m = ma as matrix[i64, 2, 2];
    expr n = mb as matrix[i64, 2, 2];
    expr p = m * n;
    io::print[p[0, 0], " ", p[0, 1], " ", p[1, 0], " ", p[1, 1], " | "];
    expr col: array[i64, 2] = [5, 6];
    expr mv = m * (col as vector[i64, 2]);
    io::print[mv[0], " ", mv[1], " | "];
    expr t = transpose[m];
    io::print[t[0, 0], " ", t[0, 1], " ", t[1, 0], " ", t[1, 1], "\n"];
    expr fv: array[f64, 2] = [3.0, 4.0];
    io::print[norm[fv as vector[f64, 2]] == 5.0, " "];
    expr cube: array[i64, 2, 2, 2] = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]];
    expr tz = cube as tensor[i64, rank=3, dims=[2, 2, 2]];
    expr td = tz + tz;
    io::print[td[1, 1, 0] + td[1, 0, 1] - td[0, 1, 1], " | "];
    expr vv: vector[i64, 3] = (a + b) - (a - b) + a * 0 - b + b2 as vector[i64, 3];
    show3[vv];
    io::print["\n"];
    mut grid: array[i64, 3, 4];
    set grid[2, 3] = 9;
    io::print[grid[2][3], " ", sizeof(array[i64, 3, 2]), "\n"];
}
