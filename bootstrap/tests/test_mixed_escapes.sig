// expect-out-raw: a\tb\nc\\d\ne

use[std.io];

declare func[main] {
    op io.out[str]["a\tb\nc\\d\ne"];
}
