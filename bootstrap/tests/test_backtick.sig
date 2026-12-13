// expect-out-raw: backtick`char\n

use[std.io];

declare func[main] {
    op io.out[str]["backtick`char\n"];
}
