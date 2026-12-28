// Views of an instance around inout ops of it, each taken again or used up in time.
// expect-out: hello 5
// expect-out: ello
// expect-out: llo
// expect-out: lo
// expect-out: o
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

func step[c: inout ptr[counter]] return[bool] { return c.next[]; }

func main[] {
    mut c     = counter[n = 0, data = "hello"];
    mut view_ = c.rest[];
    expr size_ = view_.len;
    io::print[view_, " ", size_, "\n"];
    limit[c.next[]] {
        expr here = c.rest[];
        io::print[here, "\n"];
    };
    set view_ = c.rest[];
    step[addr[c]];
    set view_ = c.data;
    io::print[c.rest[][0 until 0], "o\n"];
}
