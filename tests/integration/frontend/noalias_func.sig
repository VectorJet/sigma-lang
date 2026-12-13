// noalias func (book 29.4.5): each call returns a fresh object, so the
// optimizer may treat results of different calls as disjoint. The program
// must behave the same with or without the tags.
// expect-out: 42 7
use[std::io];
use[std::alloc::heap];
noalias func fresh[] return[ptr[i64]] {
    @unsafe {
        match heap::malloc[16] {
            Ok[p] => { return bitcast[p, ptr[i64]]; },
            Err[e] => { return bitcast[0, ptr[i64]]; },
        };
    };
}
func main[] {
    expr a = fresh[];
    expr b = fresh[];
    set deref[a] = 30;
    set deref[b] = 7;
    expr v = deref[a] + 12;
    io::print[v, " ", deref[b], "\n"];
}
