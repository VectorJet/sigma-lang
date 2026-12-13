// expect-out-raw: 42-712345

use[std.io];

declare func[main]() {
    expr[x] = 42;
    op io.out[int][x];
    expr[y] = 0 - 7;
    op io.out[int][y];
    op io.out[int][12345];
}
