// rows of an error that was handled do not leak into the next one: the
// first attach after a trace start clears the old rows (book 23.7.3)
// expect-stderr: [Zork][Runtime] error: LoadError.Missing
// expect-stderr:    = note: second
// expect-exit: 1
use[std::zork];
errset LoadError { Missing; Corrupt; }
func fail_with[t: str] return[i64!LoadError] {
    zork::attach_note[t];
    return Err[LoadError.Missing];
}
func main[] return[i64!LoadError] {
    match fail_with["first"] {
        Ok[v] => {},
        Err[e] => {},
    };
    expr v = fail_with["second"]?;
    return Ok[v];
}
