// expect-out-raw: hello\nworld\n

use[std.io];

declare func[main]() return[void] {
    op io.println[str, "hello"];
    op io.println[str, "world"];
}
