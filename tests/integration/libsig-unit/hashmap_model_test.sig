// std::collections::hashmap against a plain array that models it: random
// put / remove / lookup over a small key range, so slots are reused, walks
// cross tombstones and the table is rebuilt at the same size and at twice it.
// flags: --test
// args: -q
// expect-out: test result: ok. 4 passed; 0 failed; 0 filtered out
use[std::alloc::heap];
use[hashmap, hashmap_i64, hashmap_new from std::collections::hashmap];

const KEYS: i64 = 600;

func next[x: u64] return[u64] {
    mut v = x;
    set v = v ^^ (v << 13);
    set v = v ^^ (v >> 7);
    return v ^^ (v << 17);
}

// 0 when the map did what the model did, else the step that differed
func walk[m0: hashmap[i64, i64], spread: i64, seed: u64] return[i64] {
    mut m                        = m0;
    mut model: array[i64, KEYS]; // the value, 0 for none
    mut live: i64 = 0;
    mut x         = seed;
    over[n = 1 to 40000] {
        set x    = next[x];
        expr i   = ((x >> 8) % (KEYS as u64)) as i64;
        expr key = (i - KEYS / 2) * spread;
        expr had = model[i] != 0;
        if[(x & 7) < 3] {
            match m.put[key, n] {
                Ok[old] => {
                    if[old != had] { return n; };
                },
                Err[_] => { return 0 - 1; },
            };
            if[!had] { set live += 1; };
            set model[i] = n;
        } elif[(x & 7) < 6] {
            if[m.remove[key] != had] { return n; };
            if[had] { set live -= 1; };
            set model[i] = 0;
        } else {
            if[m.get_or[key, 0] != model[i] || m.contains[key] != had] { return n; };
        };
        if[m.count[] != live] { return n; };
    };
    mut sum: i64  = 0;
    mut want: i64 = 0;
    mut it        = m.iter[];
    limit[it.next[]] {
        set sum += it.key[] * 7 + it.value[];
    };
    over[i = 0 until KEYS] {
        expr key = (i - KEYS / 2) * spread;
        if[m.get_or[key, 0] != model[i]] { return 0 - 2; };
        if[model[i] != 0] {
            set want += key * 7 + model[i];
        };
    };
    m.deinit[];
    if[sum != want] { return 0 - 3; };
    return 0;
}

func test_integer_keys[] {
    test::check[walk[hashmap_i64[i64][heap::default_allocator[]], 1, 88172645463325252] == 0, "hashmap_model"];
    // keys that differ only above bit 32
    test::check[walk[hashmap_i64[i64][heap::default_allocator[]], 4294967296, 1234567] == 0, "hashmap_model"];
}

func same[a: i64, b: i64] return[bool] {
    return a == b;
}

// a hash that puts every key in the same few groups
func poor[k: i64] return[u64] {
    return (k & 3) as u64;
}

func test_called_hash[] {
    test::check[walk[hashmap_new[i64, i64][heap::default_allocator[], poor, same], 1, 99] == 0, "hashmap_model"];
}

func test_empty_map[] {
    mut m = hashmap_i64[i64][heap::default_allocator[]];
    test::check[!m.remove[0] && !m.contains[5] && m.get_or[0 - 1, 9] == 9, "hashmap_model"];
    m.deinit[];
}

// reserve: entries survive it, and no put up to n rebuilds the table
func test_reserve[] {
    mut m = hashmap_i64[i64][heap::default_allocator[]];
    over[i = 0 until 5] {
        m.put[i, i * 3];
    };
    mut slots: i64 = 0;
    match m.reserve[1000] {
        Ok[n] => { set slots = n; },
        Err[_] => {},
    };
    test::check[slots == 2048, "hashmap_reserve"];
    over[i = 5 until 1000] {
        m.put[i, i * 3];
    };
    mut good = m.count[] == 1000;
    over[i = 0 until 1000] {
        if[m.get_or[i, 0 - 1] != i * 3] { set good = false; };
    };
    test::check[good, "hashmap_reserve"];
    match m.reserve[10] {
        Ok[n] => { test::check[n == slots, "hashmap_reserve"]; },
        Err[_] => { test::check[false, "hashmap_reserve"]; },
    };
    mut refused = false;
    match m.reserve[1 << 62] {
        Ok[_] => {},
        Err[_] => { set refused = true; },
    };
    test::check[refused && m.count[] == 1000, "hashmap_reserve"];
    m.deinit[];
}
