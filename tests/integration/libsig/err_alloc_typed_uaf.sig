// free_slice consumes the owned slice: using it afterwards is rejected.
// expect-error: S017
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::alloc::heap];
func main[] {
    expr a = heap::default_allocator[];
    match alloc_slice[i64][a, 4] {
        Ok[s] => {
            free_slice[i64][a, s];
            free_slice[i64][a, s];
        },
        Err[e] => {},
    };
}
