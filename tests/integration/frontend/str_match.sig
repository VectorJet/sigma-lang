// str patterns and == / != compare bytes at run time (book 10.9, 6.x).
// expect-out: two other true false true
// stdin: two
use[std::io];
func name_of[s: str] return[str] {
    return match s {
        "one" => "one",
        "two" => "two",
        _ => "other",
    };
}
func main[] {
    mut buf: array[u8, 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    expr n = io::readln[buf[..]];
    expr line = buf[0..n - 1] as str;
    io::print[
        name_of[line],
        " ",
        name_of["three"],
        " ",
        line == "two",
        " ",
        line != "two",
        " ",
        "abc" < "abd" && "ab" < "abc" && "b" > "abc",
        "\n",
    ];
}
