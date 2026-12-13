// expect-out-raw: path\\to\\file\n

use[std.io];

declare func[main] {
    op io.out[str]["path\\to\\file\n"];
}
