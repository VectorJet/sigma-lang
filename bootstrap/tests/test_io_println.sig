// expect-out-raw: 777\nok

use[std.io];

declare func[main]() {
    expr[x] = 777;
    op io.println[int][x];
    op io.out[str]["ok"];
}
