// libsig collections: a negative index of a vector is out of bounds, reported
// as such and not as a cast that does not fit.
// expect-out: 7
// expect-exit: 12
use[std::alloc::page];
use[std::collections::vector];
use[std::io];

func main[] {
    mut xs = vector::vector_new[i64][page::page_allocator[]];
    xs.push[7];
    io::print[xs.get[0], "\n"];
    io::print[xs.get[-1], "\n"];
}
