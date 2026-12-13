// A dense match on chars dispatches through a jump table too (book 10.18):
// the char widens to 64 bits, the lowest pattern is subtracted, and
// anything outside the table takes the default.
// expect-out: 1 2 3 4 0 0 5
use[std::io];

func kind[c: char] return[i64] {
    return match c {
        'a' => 1,
        'e' => 1,
        'i' => 1,
        'b' => 2,
        'c' => 3,
        'd' => 4,
        'h' => 5,
        _ => 0,
    };
}

func main[] {
    io::print[
        kind['a'],
        " ",
        kind['b'],
        " ",
        kind['c'],
        " ",
        kind['d'],
        " ",
        kind['z'],
        " ",
        kind['A'],
        " ",
        kind['h'],
        "\n",
    ];
}
