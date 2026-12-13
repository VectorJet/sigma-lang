// expect-out-raw: line1\nline2\nline3

use[std.io];

declare func[main] {
    op io.out[str]["line1
line2
line3"];
}
