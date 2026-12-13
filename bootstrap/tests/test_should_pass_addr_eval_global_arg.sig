// Positive test: normal code without addr escape should compile fine
// This verifies the eval addr-escape check doesn't misfire on safe code.
// expect-out-raw: ok

use[std.io];

declare func[main] {
    op io.out[str]["ok"];
}
