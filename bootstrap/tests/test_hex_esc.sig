// expect-out-raw: Hello!\n

use[std.io];

declare func[main] {
    op io.out[str]["Hello\x21\x0a"];
}
