// expect-out-raw: A\nB\n

use[std.io];

declare func[main]() return[void] {
    op io.println[byte, 65];
    op io.println[byte, 66];
}
