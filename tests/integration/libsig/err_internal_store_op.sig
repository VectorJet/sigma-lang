// A store operation marked internal/private is not callable through method
// syntax from outside its package either (C040, book 18.7).
// expect-error: C040
use[std::alloc::heap];
use[tree_i64 from std::collections::tree];
func main[] {
    expr a = heap::default_allocator[];
    mut t = tree_i64[i64][a];
    @unsafe {
        expr n = t.first_node[];
    };
}
