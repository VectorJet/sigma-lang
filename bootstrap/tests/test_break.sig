// expect-out-raw: 1133

use[std.io];

declare func[main]() return[void] {
    expr[r1] = 0;
    limit[i = 0][i < 3][i += 1] {
        expr[r1] = r1 + 1;
        break;
    }
    eval io.out[int][r1];

    expr[r2] = 0;
    limit[j = 0][j < 10][j += 1] {
        expr[r2] = r2 + 1;
        break;
    }
    eval io.out[int][r2];

    expr[r3] = 0;
    limit[k = 0][k < 3][k += 1] {
        expr[r3] = r3 + 1;
    }
    eval io.out[int][r3];

    expr[r4] = 0;
    limit[a = 0][a < 3][a += 1] {
        limit[b = 0][b < 5][b += 1] {
            break;
        }
        expr[r4] = r4 + 1;
    }
    eval io.out[int][r4];
}
