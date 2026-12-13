// expect-out-raw: 42\n99\n

use[std.io];

declare func[main]() return[void] {
    op io.println[int, 42];
    op io.println[int, 99];
}
