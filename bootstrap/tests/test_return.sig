// expect-out-raw: before return\n

use[std.io];

declare func[main] {
    op io.out[str]["before return\n"];
    return;
    op io.out[str]["after return\n"];
}
