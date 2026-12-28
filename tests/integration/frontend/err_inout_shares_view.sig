// The instance of an inout op cannot be reached by another argument (S019).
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

func skip[c: inout ptr[counter], s: str] { set c.n += s.len as i64; }

func main[] {
    mut c = counter[n = 0, data = "hello"];
    skip[addr[c], c.rest[]];
}
