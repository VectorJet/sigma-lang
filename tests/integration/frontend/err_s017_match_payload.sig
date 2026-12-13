// The payload of `Ok[p]` on a call returning `own T!E` owns the block:
// freeing it twice is a use after move (S017, book 5.10).
// expect-error: S017
use[std::alloc::heap];
func main[] {
    match heap::malloc[16] {
        Ok[p] => {
            heap::free[p];
            heap::free[p];
        },
        Err[e] => {},
    };
}
