// What one turn of a loop keeps, the condition of the next ends (book 5.11).
// expect-error: S018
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

func main[] {
    mut c    = counter[n = 0, data = "hello"];
    mut last = "";
    limit[c.next[]] {
        io::print[last, "\n"];
        set last = c.rest[];
    };
}
