// examples/apps/siglisp/coda.sig — two encores for Σ-Lisp's report: symbolic
// differentiation kept as a formula tree (book 21.4), and the vector /
// matrix types of the math layer (book 2.2.3).

use[std::io];

/*
 * ── calculus, done at compile time ──────────────────────────────────────
 * a formula is a compile-time value (sym); grad walks the tree, and
 * `@eval` substitutes numbers — constants fold, run-time values become
 * plain arithmetic.
 */

expr poly: sym   = x ^ 3 - 2 * x + 1;
expr poly_d: sym = grad[poly wrt x];

expr inverse: sym   = 1.0 / x;
expr inverse_d: sym = grad[inverse wrt x];

expr surface: sym    = x * y + y ^ 3;
expr surface_dy: sym = grad[surface wrt y];

func calculus[] {
    io::print[
        "  d/dx (x³ - 2x + 1) at -1, 0, 2 = ",
        @eval[poly_d, x = 0 - 1],
        ", ",
        @eval[poly_d, x = 0],
        ", ",
        @eval[poly_d, x = 2],
        "\n",
        "  d/dx (1/x) at 2 = ",
        @eval[inverse_d, x = 2.0],
        "\n",
        "  d/dy (xy + y³) at (2, 3) = ",
        @eval[surface_dy, x = 2, y = 3],
        "\n",
    ];
}

// ── the math types ──────────────────────────────────────────────────────

func linear_algebra[] {
    expr u: array[i64, 3] = [1, 2, 3];
    expr v: array[i64, 3] = [4, 5, 6];
    expr uv               = u as vector[i64, 3];
    expr vv               = v as vector[i64, 3];
    io::print["  u = (1, 2, 3), v = (4, 5, 6)\n  u + v = ("];
    expr s = uv + vv;
    io::print[s[0], ", ", s[1], ", ", s[2], "), u·v = ", dot[uv, vv]];
    expr c = cross[uv, vv];
    io::print[", u×v = (", c[0], ", ", c[1], ", ", c[2], ")\n"];
    expr leg: array[f64, 2] = [3.0, 4.0];
    io::print["  |(3, 4)| = ", norm[leg as vector[f64, 2]], "\n"];
    expr ma: array[i64, 2, 2] = [[1, 2], [3, 4]];
    expr mb: array[i64, 2, 2] = [[5, 6], [7, 8]];
    expr m                    = ma as matrix[i64, 2, 2];
    expr n                    = mb as matrix[i64, 2, 2];
    expr p                    = m * n;
    io::print[
        "  [[1,2],[3,4]] · [[5,6],[7,8]] = [",
        p[0, 0],
        ", ",
        p[0, 1],
        "; ",
        p[1, 0],
        ", ",
        p[1, 1],
        "], transpose = [",
    ];
    expr t = transpose[m];
    io::print[t[0, 0], ", ", t[0, 1], "; ", t[1, 0], ", ", t[1, 1], "]\n"];
}
