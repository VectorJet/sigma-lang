// expect-out-raw: line1\nline2\n

use[std.io];

declare func[main] {
    op io.out[str]["line1\nline2\n"];
}
