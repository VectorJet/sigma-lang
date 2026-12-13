// expect-out-raw: 1\n0\n

use[std.io];

declare func[main]() return[void] {
    op io.println[bool, 1];
    op io.println[bool, 0];
}
