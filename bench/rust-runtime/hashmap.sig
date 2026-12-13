/*
 * rustc-perf runtime-benchmarks/hashmap: insert / remove / find / find
 * misses / iterate over 1M i64 -> i64 entries. Rust uses hashbrown with
 * FxHash; this uses std::collections::hashmap (linear probing, splitmix64).
 * CAP mirrors hashbrown's capacity() for a 1M map (2^21 buckets * 7/8),
 * which the Rust loops run over.
 */
use[std::io];
use[std::time];
use[std::alloc::heap];
use[std::alloc::allocator];
use[hashmap from std::collections::hashmap];
use[hashmap_i64 from std::collections::hashmap];

const COUNT: i64 = 1000000;
const CAP: i64   = 1835008;
const RUNS: i64  = 4;
const WARM: i64  = 1;

func map_1m[a: allocator::allocator] return[hashmap[i64, i64]] {
    mut m = hashmap_i64[i64][a];
    over[i = 0 until CAP] {
        m.put[i, i];
    };
    return m;
}

func report[name: str, it: i64, ns: i64, check: i64] {
    if[it >= WARM] {
        io::print[name, " ", ns, " ", check, "\n"];
    };
}

func main[] {
    expr a  = heap::default_allocator[];
    mut big = map_1m[a];

    over[it = 0 until RUNS] {
        mut m = hashmap_i64[i64][a];
        over[i = 0 until COUNT * 2] {
            m.put[i, i];
        };
        m.clear[];
        expr t0 = time::nanos[];
        over[i = 0 until COUNT] {
            m.put[i, i];
        };
        expr ns = time::nanos[] - t0;
        report["hashmap_insert_1m", it, ns, m.count[]];
        m.deinit[];
    };

    over[it = 0 until RUNS] {
        mut m   = map_1m[a];
        expr t0 = time::nanos[];
        over[i = 0 until CAP] {
            m.remove[i];
        };
        expr ns = time::nanos[] - t0;
        report["hashmap_remove_1m", it, ns, m.count[]];
        m.deinit[];
    };

    over[it = 0 until RUNS] {
        mut s: i64 = 0;
        expr t0    = time::nanos[];
        over[i = 0 until CAP] {
            set s = s +% big.get_or[i, 0];
        };
        expr ns = time::nanos[] - t0;
        report["hashmap_find_1m", it, ns, s];
    };

    over[it = 0 until RUNS] {
        mut s: i64 = 0;
        expr t0    = time::nanos[];
        over[i = CAP until CAP * 2] {
            set s = s +% big.get_or[i, 1];
        };
        expr ns = time::nanos[] - t0;
        report["hashmap_find_misses_1m", it, ns, s];
    };

    over[it = 0 until RUNS] {
        mut s: i64 = 0;
        expr t0    = time::nanos[];
        mut j      = big.next_slot[0];
        limit[j >= 0] {
            set s = s +% big.value_at[j];
            set j = big.next_slot[j + 1];
        };
        expr ns = time::nanos[] - t0;
        report["hashmap_iterate_1m", it, ns, s];
    };
    big.deinit[];
}
