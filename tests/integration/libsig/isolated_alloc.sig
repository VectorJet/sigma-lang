// Isolated code can allocate through an allocator value: the allocator's
// operations are isolated and its function pointers carry that level.
// expect-out: ok
use[std::io];
use[std::thread];
use[std::alloc::page];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::alloc::allocator];

isolated func fill_and_free[a: allocator::allocator, n: i64] return[i64] {
    match alloc_slice[i64][a, n] {
        Ok[s] => {
            over[i = 0 until n] { set s[i] = (i as i64) + 1; };
            mut sum: i64 = 0;
            over[i = 0 until n] { set sum += s[i]; };
            free_slice[i64][a, s];
            return sum;
        },
        Err[e] => { return 0 - 1; },
    };
}

func main[] {
    expr a = page::page_allocator[];
    expr t = thread::spawn[closure[][] {
        expr pa = page::page_allocator[];
        expr r = fill_and_free[pa, 10];
    }];
    expr here = fill_and_free[a, 10];
    thread::join[t];
    if[here == 55] {
        io::print["ok\n"];
    };
}
