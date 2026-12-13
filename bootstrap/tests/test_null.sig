// expect-out-raw: before\u0000after\n

use[std.io];

declare func[main] {
    op io.out[str]["before\0after\n"];
}
