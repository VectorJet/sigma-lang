// A view taken out of a result cannot leave the function of what it views.
// expect-error: S012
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

func first[] return[str] {
    mut b = box[n = 0, data = "hi"];
    match b.some[] {
        Ok[v] => { return v; },
        Err[e] => { return ""; },
    };
}

func main[] { io::print[first[], "\n"]; }
