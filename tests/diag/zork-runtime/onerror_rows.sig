// zork::note / fix in onerror bodies: rows printed above the trace,
// innermost first (book 23.7.3).
// expect-stderr: [Zork][Runtime] error: LoadError.Corrupt
// expect-stderr:    = note: assets/level1.dat
// expect-stderr:    = fix:  Check the file's header.
// expect-stderr:    = note: while starting up
// expect-stderr:    = trace: tests/diag/zork-runtime/onerror_rows.sig:12:28
// expect-exit: 1
use[std::zork];
errset LoadError { Missing; Corrupt; }
func read_part[n: i64] return[i64!LoadError] {
    if[n == 2] { return Err[LoadError.Corrupt]; };
    return Ok[n * 10];
}
func load[path: str] return[i64!LoadError] {
    onerror[e] {
        zork::note[path];
        zork::fix["Check the file's header."];
    };
    expr a = read_part[2]?;
    return Ok[a];
}
func main[] return[i64!LoadError] {
    onerror[e] { zork::note["while starting up"]; };
    expr v = load["assets/level1.dat"]?;
    return Ok[v];
}
