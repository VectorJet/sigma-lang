// expect-halt

use[std.io];

declare func[main] {
    expr[x] = 42;
    op io.out[str]["func test: "];
    halt;
}
