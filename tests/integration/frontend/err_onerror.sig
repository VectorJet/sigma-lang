// S105 (book 23.7.3): onerror outside a T!E function, and onerror bodies
// that would leave the scope (?, return, break). e is read only (S009).
// expect-error: S105
// expect-error: S009
// expect-errors: 5
errset E { A; }
func f[] return[i64!E] { return Err[E.A]; }
func plain[] return[i64] {
    onerror[e] { e; };
    return 0;
}
func g[] return[i64!E] {
    onerror[e] {
        expr v = f[]?;
        return Ok[1];
    };
    limit[true] {
        onerror[e] { break; };
        break;
    };
    return Ok[0];
}
func h[] return[i64!E] {
    onerror[e] { set e = E.A; };
    return Ok[0];
}
func main[] return[i64] { return 0; }
