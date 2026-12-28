// What an arm takes out of a result is a view of what the result is one of.
// expect-error: S018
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

func main[] {
    mut b    = box[n = 0, data = "hi"];
    mut kept = "";
    match b.some[] {
        Ok[v] => { set kept = v; },
        Err[e] => {},
    };
    b.grow[];
    io::print[kept, "\n"];
}
