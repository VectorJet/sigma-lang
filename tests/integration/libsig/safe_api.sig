// The standard library's public surface is safe: this program has no unsafe
// function and no unsafe block, yet uses the collections, heap, files,
// process, time and math APIs (book 5.15).
// expect-out: ok
use[std::io];
use[std::core::errors];
use[std::thread];
use[std::fs];
use[std::fs::file];
use[std::alloc::heap];
use[std::core::math];
use[std::process::args];
use[std::process::env];
use[std::time::clock];
use[vector_new from std::collections::vector];
use[hashmap_i64 from std::collections::hashmap];
use[stack_new from std::collections::stack];
use[queue_new from std::collections::queue];
use[tree_i64 from std::collections::tree];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

func is_ok[r: i64!errors::CoreError, want: i64] return[bool] {
    match r {
        Ok[v] => { return v == want; },
        Err[e] => { return false; },
    };
}

func body[] return[i64!errors::CoreError] {
    expr a = heap::default_allocator[];
    mut xs = vector_new[i64][a];
    xs.push[42]?;
    xs.push[100]?;
    check[xs.get[0] == 42 && xs.get[1] == 100 && xs.count[] == 2, "vector"];
    check[xs.pop[] == 100 && xs.count[] == 1, "vector pop"];
    xs.deinit[];

    mut m = hashmap_i64[i64][a];
    m.put[1, 10]?;
    m.put[2, 20]?;
    check[m.get_or[1, 0] == 10 && m.get_or[3, 99] == 99 && m.contains[2], "hashmap"];
    m.deinit[];

    mut st = stack_new[i64][a];
    st.push[5]?;
    check[st.pop[] == 5, "stack"];
    st.deinit[];

    mut q = queue_new[i64][a];
    q.push_back[1]?;
    q.push_back[2]?;
    check[q.pop_front[] == 1 && q.pop_front[] == 2, "queue"];
    q.deinit[];

    mut tr = tree_i64[i64][a];
    tr.put[5, 50]?;
    tr.put[3, 30]?;
    tr.put[8, 80]?;
    check[is_ok[tr.min_key[], 3] && is_ok[tr.max_key[], 8] && is_ok[tr.next_key[5], 8], "tree keys"];
    check[is_ok[tr.prev_key[5], 3] && is_ok[tr.ceil_key[4], 5] && is_ok[tr.get[5], 50], "tree lookups"];
    check[!is_ok[tr.get[6], 0] && !is_ok[tr.next_key[8], 0], "tree misses"];
    tr.deinit[];

    match heap::malloc[32] {
        Ok[p] => { heap::free[p]; },
        Err[e] => { check[false, "malloc"]; },
    };

    check[math::sqrt[16.0] == 4.0, "sqrt"];
    check[clock::now[] > 0, "clock"];
    check[args::has["--no-such-flag-xyz"] == false, "args"];
    check[env::has["SIGMA_NO_SUCH_VAR_XYZ"] == false, "env"];

    expr p = "safe_api_tmp.txt";
    file::save[p, "hello"]catch[0];
    match file::load[p] {
        Ok[s] => { check[s == "hello", "fs roundtrip"]; },
        Err[e] => { check[false, "fs load"]; },
    };
    fs::remove[p]catch[0];

    expr t = thread::spawn[closure[][] { }];
    thread::join[t];
    return Ok[0];
}

func main[] {
    match body[] {
        Ok[v] => { io::print["ok\n"]; },
        Err[e] => { io::print["failed\n"]; },
    };
}
