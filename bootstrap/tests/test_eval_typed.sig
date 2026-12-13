// Spec §9: eval with type annotations (void, num, sym, bool)
// expect-out-raw: hello\n

use[std.io];

declare func[main]() return[void] {
    eval void io.out[str]["hello\n"];
}
