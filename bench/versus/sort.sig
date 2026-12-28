/*
 * sort own|std N — see sort.c. std is std::core::sort.
 */
use[std::io];
use[std::time];
use[std::script];
use[std::alloc::heap];
use[std::core::sort];
use[std::core::strings];
use[std::num::prng];
use[std::alloc::allocator];

func quick[a: mut slice[i64], from_at: i64, end: i64] {
    mut lo = from_at;
    mut hi = end;
    limit[hi - lo > 16] {
        expr x = a[lo];
        expr y = a[lo + (hi - lo) / 2];
        expr z = a[hi - 1];
        mut p  = y;
        if[x < y] {
            if[y >= z] {
                if[x < z] { set p = z; } else { set p = x; };
            };
        } elif[x < z] {
            set p = x;
        } elif[y < z] {
            set p = z;
        };
        mut i = lo;
        mut j = hi - 1;
        limit[i <= j] {
            limit[a[i] < p] { set i += 1; };
            limit[a[j] > p] { set j -= 1; };
            if[i <= j] {
                expr t   = a[i];
                set a[i] = a[j];
                set a[j] = t;
                set i += 1;
                set j -= 1;
            };
        };
        if[j + 1 - lo < hi - i] {
            quick[a, lo, j + 1];
            set lo = i;
        } else {
            quick[a, i, hi];
            set hi = j + 1;
        };
    };
    over[i = lo + 1 until hi] {
        expr v = a[i];
        mut j  = i;
        limit[j > lo && a[j - 1] > v] {
            set a[j] = a[j - 1];
            set j -= 1;
        };
        set a[j] = v;
    };
}

func main[] return[i64!_] {
    expr n     = strings::parse_i64[script::arg[1]]?;
    mut a      = allocator::alloc_slice[i64][heap::default_allocator[], n]?;
    mut random = prng::splitmix64_new[7];
    over[i = 0 until n] { set a[i] = (random.next_u64[] >> 1) as i64; };
    expr t0 = time::nanos[];
    if[script::arg[0] == "own"] { quick[a[..], 0, n]; } else { sort::sort[a[..]]; };
    expr ns    = time::nanos[] - t0;
    mut h: u64 = 0;
    over[i = 0 until n] {
        if[i > 0 && a[i - 1] > a[i]] {
            panic["not sorted"];
        };
        set h = h *% 31 +% (a[i] as u64);
    };
    io::print[ns, " ", (h >> 1) as i64, "\n"];
    return Ok[0];
}
