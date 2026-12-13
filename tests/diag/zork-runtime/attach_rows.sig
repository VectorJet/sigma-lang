// zork::attach_* right before `return Err`: the rows survive the trace start
// and print with the error; an onerror row above adds to them (book 23.7.3).
// A plain errset's variant prints under its type's name.
// expect-stderr: [Zork][Runtime] error: LoadError.Corrupt
// expect-stderr:    = note: part 2 of assets/level1.dat
// expect-stderr:    = fix:  Re-export the level.
// expect-stderr:    = note: while starting up
// expect-exit: 1
use[std::zork];
errset LoadError { Missing; Corrupt; }
func read_part[n: i64] return[i64!LoadError] {
    if[n == 2] {
        zork::attach_note_with["part 2 of ", "assets/level1.dat"];
        zork::attach_fix["Re-export the level."];
        return Err[LoadError.Corrupt];
    };
    return Ok[n * 10];
}
func main[] return[i64!LoadError] {
    onerror[e] { zork::note["while starting up"]; };
    expr v = read_part[2]?;
    return Ok[v];
}
