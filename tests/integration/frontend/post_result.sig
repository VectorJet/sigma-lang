// post[...] on a T!E function (book 17.3): result is the Ok payload, and
// an Err return is not checked. f[-1] returns Ok[-1], which violates it.
// expect-out: 7
// expect-out: 3
// expect-exit: 11
use[std::io];
errset E { Bad; }
func f[x: i64] return[i64!E] post[result >= 0] {
    if[x == 99] {
        return Err[E.Bad];
    };
    return Ok[x];
}
func main[] return[i64] {
    expr a = f[99] catch[e] { 7 };
    io::print[a, "\n"];
    expr b = f[3] catch[e] { 7 };
    io::print[b, "\n"];
    expr c = f[0 - 1] catch[e] { 7 };
    io::out[c];
    return 0;
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
