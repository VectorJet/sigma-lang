// onerror[e] (book 23.7.3): runs on error exits only, with the error bound;
// the error still reaches the caller.
// expect-out: load a.cfg failed: Corrupt
// expect-out: direct: Missing
// expect-out: 0 0 1
use[std::io];
errset LoadError { Missing; Corrupt; }
func read_part[n: i64] return[i64!LoadError] {
    if[n == 2] { return Err[LoadError.Corrupt]; };
    return Ok[n * 10];
}
func load[path: str] return[i64!LoadError] {
    onerror[e] {
        io::println[["load ", path, " failed: ", @tagName[e]]];
    };
    expr a = read_part[1]?;
    expr b = read_part[2]?;
    return Ok[a + b];
}
func direct[] return[i64!LoadError] {
    onerror[e] { io::println[["direct: ", @tagName[e]]]; };
    return Err[LoadError.Missing];
}
func fine[] return[i64!LoadError] {
    onerror[e] { io::println[["never"]]; };
    return Ok[1];
}
func main[] return[i64] {
    expr x = load["a.cfg"] catch[0];
    expr y = direct[] catch[0];
    expr z = fine[] catch[0];
    io::println[[x, " ", y, " ", z]];
    return 0;
}
