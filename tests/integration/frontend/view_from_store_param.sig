// A function may return a view of a store it was passed by value when it says so;
// a number in a result is no view, whatever the call it came from.
// expect-out: hi
// expect-out: 0 1
use[std::io];

errset E {
    Closed;
}

store box {
    mut n: i64;
    data:  str;

    op grow[self: inout box] { set self.n += 1; }

    op all[self: box] return[str from self] { return self.data; }

    op some[self: box] return[str!E from self] {
        if[self.n > 9] { return Err[E.Closed]; };
        return Ok[self.data];
    }

    op size[self: box] return[i64!E] {
        if[self.n > 9] { return Err[E.Closed]; };
        return Ok[self.n];
    }
}

func whole[b: box] return[str from b] { return b.all[]; }

func main[] {
    mut b = box[n = 0, data = "hi"];
    io::print[whole[b], "\n"];
    match b.size[] {
        Ok[n] => { b.grow[]; io::print[n, " ", b.n, "\n"]; },
        Err[e] => { b.grow[]; },
    };
}
