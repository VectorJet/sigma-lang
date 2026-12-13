// expect-out-raw: 42-712345

use[std.io];

declare func[main]() return[void] {
    eval void io.out[int][42];
    eval void io.out[int][-7];
    eval void io.out[int][12345];
}
