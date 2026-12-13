// std/option and std/result (book 25.5.12-25.5.13): helpers over T | null
// and Result[T, E].
// expect-out: true false 7 3 | true false 5 9 12
use[std::io];
use[std::core::option];
use[std::core::result];
errset E {
    Bad;
}
func half[n: i64] return[i64!E] {
    if[n % 2 != 0] {
        return Err[E.Bad];
    };
    return Ok[n / 2];
}
func main[] {
    expr some: ?i64 = 7;
    expr none: ?i64 = null;
    io::print[
        option::is_some[some],
        " ",
        option::is_some[none],
        " ",
        option::unwrap_or[some, 3],
        " ",
        option::unwrap_or[none, 3],
        " | ",
    ];
    expr good = half[10];
    expr bad = half[7];
    io::print[
        result::is_ok[good],
        " ",
        result::is_ok[bad],
        " ",
        result::unwrap_or[good, 9],
        " ",
        result::unwrap_or[bad, 9],
        " ",
    ];
    expr tripled = result::map[good, closure[][v: i64] return[i64] { return v + 7; }];
    io::print[result::unwrap_or[tripled, 0], "\n"];
}
