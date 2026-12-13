// expect-halt
// expect-out-raw: before halt\n

use[std.io];

declare func[main] {
    op io.out[str]["before halt\n"];
    halt;
    op io.out[str]["after halt\n"];
}
