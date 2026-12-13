// An error with context is a store[enum] used as E (book 23.4.1).
// expect-out: foo
use[std::io];
store[enum] LispError { Unbound[str]; Arity[i64]; }
func look[k: i64] return[i64!LispError] {
    if[k == 0] {
        return Err[LispError.Unbound["foo"]];
    };
    return Ok[k];
}
func main[] {
    match look[0] {
        Ok[v] => io::out[v],
        Err[e] => match e { Unbound[s] => io::out[s], Arity[n] => io::out[n] },
    };
    io::out["\n"];
}
