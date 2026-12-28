// A store passed by value is lent noescape: it cannot be lent on inout, or the
// caller would not know that its views ended (book 5.9.1, 5.11).
// expect-error: S019
use[std::io];

store counter {
    mut n: i64;
    data:  str;

    op next[self: inout ptr[counter]] return[bool] {
        set self.n += 1;
        return self.n < 4;
    }

    op rest[self: noescape ptr[counter]] return[str] {
        return self.data[self.n until self.data.len];
    }
}

func step[c: counter] return[bool] { return c.next[]; }

func main[] {
    mut c = counter[n = 0, data = "hello"];
    step[c];
}
