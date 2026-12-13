// Should fail: duplicate namespace declarations
// expect-error: 1 error[D024]

use[std.io];
use[custom.io];  // 'io' namespace already declared

declare func[main] {
    op io.out[str]["hello\n"];
}
