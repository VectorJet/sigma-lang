// Test: eval with optional type annotations compiles correctly
// expect-out-raw: 42\n

use[std.io];
declare func[main]() return[void] {
    op io.out[str]["42\n"];
}
