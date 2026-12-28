// std::core::sort: every length to 200 in every shape, all kinds of numbers, orders by closure, stability, worst cases.
// flags: --test
// args: -q
// expect-out: test result: ok. 11 passed; 0 failed; 0 filtered out
use[std::core::sort];
use[std::num::prng];
use[std::core::strings];
use[std::alloc::heap];
use[vector_new, vector_sort, vector_sort_by from std::collections::vector];

store record {
    key: i64;
    at: i64;
    more: array[i64, 5];
}

// shapes: 0 random, 1 few values, 2 all equal, 3 up, 4 down, 5 up and down, 6 up but one, 7 teeth
func shape[s: mut slice[i64], kind: i64, r: prng::xoshiro256] {
    expr n = s.len as i64;
    over[i = 0 until n] {
        set s[i] = match kind {
            0 => (r.next_u64[] >> 1) as i64 - (1 << 62),
            1 => r.below[4] as i64,
            2 => 7,
            3 => i,
            4 => n - i,
            _ => i % 9,
        };
        if[kind == 5 && i < n / 2] { set s[i] = i; };
        if[kind == 5 && i >= n / 2] { set s[i] = n - i; };
        if[kind == 6] { set s[i] = i; };
    };
    if[kind == 6 && n > 0] { set s[r.below[n as u64] as i64] = -1; };
}

// the same numbers in the same number, whatever their order
func mixed[s: slice[i64]] return[u64] {
    mut h: u64 = 0;
    over[i = 0 until s.len] {
        expr x = ((((s[i] >> 32) & 0xffffffff) as u64) << 32 | ((s[i] & 0xffffffff) as u64)) *% 0x9e3779b97f4a7c15;
        set h = h +% ((x ^^ (x >> 29)) *% 0xbf58476d1ce4e5b9);
    };
    return h;
}

func test_every_length_and_shape[] {
    mut r = prng::new[1];
    mut a: array[i64, 202];
    over[n = 0 until 201] {
        over[kind = 0 until 8] {
            set a[0]     = 12345;
            set a[n + 1] = 54321;
            shape[a[1 until n + 1], kind, r];
            expr before = mixed[a[1 until n + 1]];
            sort::sort[a[1 until n + 1]];
            test::check[sort::is_sorted[a[1 until n + 1]], "in order"];
            test::check[mixed[a[1 until n + 1]] == before, "the same numbers"];
            test::check[a[0] == 12345 && a[n + 1] == 54321, "nothing beside them"];
        };
    };
}

func test_long[] {
    mut r = prng::new[2];
    mut v = vector_new[i64][heap::default_allocator[]];
    defer v.deinit[];
    over[kind = 0 until 8] {
        mut a: array[i64, 20000];
        shape[a[..], kind, r];
        expr before = mixed[a[..]];
        v.clear[];
        over[i = 0 until 20000] { v.push[a[i]]; };
        sort::sort[a[..]];
        vector_sort[i64][v];
        test::check[sort::is_sorted[a[..]] && mixed[a[..]] == before, "20000 in order"];
        over[i = 0 until 20000] { test::check[v.get[i] == a[i], "the vector too"]; };
    };
}

func narrow[T: num][s: mut slice[T], r: prng::xoshiro256] {
    over[t = 0 until 50] {
        over[i = 0 until s.len] { set s[i] = r.below[100] as T; };
        sort::sort[s];
        test::check[sort::is_sorted[s], "a narrow type in order"];
    };
}

func test_other_numbers[] {
    mut r = prng::new[3];
    mut a: array[u8, 300];
    mut b: array[i32, 77];
    mut c: array[u64, 100];
    mut d: array[f32, 150];
    narrow[a[..], r];
    narrow[b[..], r];
    narrow[c[..], r];
    narrow[d[..], r];
    mut e: array[i128, 90];
    narrow[e[..], r];
    // the sign bit counts in one and not in the other
    set c[5] = 0xffffffffffffffff;
    sort::sort[c[..]];
    test::check[c[99] == 0xffffffffffffffff, "unsigned"];
    set b[5] = -1;
    sort::sort[b[..]];
    test::check[b[0] == -1, "signed"];
}

func test_nans_are_last[] {
    mut r = prng::new[4];
    mut a: array[f64, 100];
    expr nan = 0.0 / 0.0;
    over[n = 0 to 100] {
        mut nans = 0;
        over[i = 0 until n] {
            set a[i] = r.next_f64[] - 0.5;
            if[r.below[3] == 0] {
                set a[i] = nan;
                set nans += 1;
            };
        };
        sort::sort[a[0 until n]];
        test::check[sort::is_sorted[a[0 until n - nans]], "numbers in order"];
        over[i = n - nans until n] { test::check[a[i] != a[i], "then NaNs"]; };
        over[i = 0 until n - nans] { test::check[a[i] == a[i], "no NaN before"]; };
    };
}

func test_records_by_key[] {
    mut r = prng::new[5];
    mut v = vector_new[record][heap::default_allocator[]];
    defer v.deinit[];
    over[i = 0 until 3000] {
        expr key = r.below[500] as i64;
        v.push[record[key = key, at = i, more = [key, i, key, i, key]]];
    };
    vector_sort_by[record][v, closure[][a: record, b: record] return[bool] { return a.key > b.key; }];
    mut sum = 0;
    over[i = 0 until 3000] {
        expr x = v.get[i];
        test::check[i == 0 || v.get[i - 1].key >= x.key, "downwards"];
        test::check[x.more[0] == x.key && x.more[1] == x.at && x.more[4] == x.key, "a record is whole"];
        set sum += x.at;
    };
    test::eq[sum, 4498500];
}

func test_words[] {
    mut w = ["pear", "", "fig", "apple", "figs", "kiwi"];
    sort::sort_by[w[..], closure[][a: str, b: str] return[bool] { return strings::compare[a, b] < 0; }];
    test::check[w[0] == "" && w[1] == "apple" && w[2] == "fig" && w[3] == "figs" && w[4] == "kiwi" && w[5] == "pear", "words"];
    expr stock = ["pear", "", "fig", "apple", "figs", "kiwi", "plum"];
    mut many: array[str, 700];
    mut spare: array[str, 350];
    expr less = closure[][a: str, b: str] return[bool] { return strings::compare[a, b] < 0; };
    over[i = 0 until 700] { set many[i] = stock[i * 5 % 7]; };
    sort::sort_stable_by[many[..], spare[..], less];
    test::check[sort::is_sorted_by[many[..], less] && many[99] == "" && many[100] == "apple", "700 words"];
    over[i = 0 until 700] { set many[i] = stock[i * 5 % 7]; };
    sort::sort_by[many[..], less];
    test::check[sort::is_sorted_by[many[..], less] && many[699] == "plum", "and unstable"];
}

// a type with no zero value
store named { who: str; by: func[i64] return[i64]; rank: i64; }

func same_rank[x: i64] return[i64] { return x; }

func test_no_zero_value[] {
    mut v = vector_new[named][heap::default_allocator[]];
    defer v.deinit[];
    over[i = 0 until 100] { v.push[named[who = "n", by = same_rank, rank = i * 37 % 100]]; };
    vector_sort_by[named][v, closure[][a: named, b: named] return[bool] { return a.rank < b.rank; }];
    over[i = 0 until 100] { test::check[v.get[i].rank == i && v.get[i].by[i] == i, "by rank"]; };
}

func test_order_with_captures[] {
    expr keys = [50, 10, 40, 20, 30];
    mut at = [0, 1, 2, 3, 4];
    expr k = keys[..];
    sort::sort_by[at[..], closure[value[k]][a: i64, b: i64] return[bool] { return k[a] < k[b]; }];
    test::check[at[0] == 1 && at[1] == 3 && at[2] == 4 && at[3] == 2 && at[4] == 0, "indices by key"];
}

func test_stable[] {
    mut r = prng::new[6];
    mut a: array[record, 260];
    mut spare: array[record, 130];
    over[n = 0 to 260] {
        over[i = 0 until n] { set a[i] = record[key = r.below[12] as i64, at = i, more = [0, 0, 0, 0, 0]]; };
        // now and then with less room than it wants
        mut room = n / 2;
        if[n % 7 == 0] { set room = n / 3; };
        sort::sort_stable_by[a[0 until n], spare[0 until room], closure[][x: record, y: record] return[bool] { return x.key < y.key; }];
        over[i = 1 until n] {
            test::check[a[i - 1].key < a[i].key || (a[i - 1].key == a[i].key && a[i - 1].at < a[i].at), "equal ones as they were"];
        };
    };
}

// McIlroy's adversary: it decides what the values are while they are compared,
// always so that the pivot is a bad one.
func test_worst_case[] {
    mut value_of: array[i64, 4000];
    mut at: array[i64, 4000];
    over[i = 0 until 4000] {
        set value_of[i] = 1000000; // not decided yet
        set at[i] = i;
    };
    // down and up: neither in order already nor backwards
    set value_of[0] = 1;
    set value_of[1] = 0;
    set value_of[2] = 2;
    mut solid = 3;
    mut guess = 0;
    mut asked = 0;
    mut v = value_of[..];
    sort::sort_by[at[..], closure[borrow[solid], borrow[guess], borrow[asked], value[v]][x: i64, y: i64] return[bool] {
        set deref[addr[asked]] += 1;
        if[v[x] == 1000000 && v[y] == 1000000] {
            if[x == guess] { set v[x] = solid; } else { set v[y] = solid; };
            set deref[addr[solid]] += 1;
        };
        if[v[x] == 1000000] { set deref[addr[guess]] = x; } elif[v[y] == 1000000] { set deref[addr[guess]] = y; };
        return v[x] < v[y];
    }];
    over[i = 1 until 4000] { test::check[value_of[at[i - 1]] <= value_of[at[i]], "in order all the same"]; };
    // n * log2 n is 47863; n * n is 16 million
    test::check[asked < 400000, "in n log n comparisons"];
}

func test_no_order_at_all[] {
    mut r = prng::new[7];
    mut a: array[i64, 502];
    over[t = 0 until 200] {
        expr n = r.below[501] as i64;
        over[i = 0 until 502] { set a[i] = i; };
        mut state = r.next_u64[];
        sort::sort_by[a[1 until n + 1], closure[borrow[state]][x: i64, y: i64] return[bool] {
            set deref[addr[state]] = state *% 6364136223846793005 +% 1442695040888963407;
            return (state >> 40) % 2 == 0;
        }];
        test::check[a[0] == 0 && a[n + 1] == n + 1, "nothing beside them"];
        over[i = 1 to n] { test::check[a[i] >= 1 && a[i] <= n, "only what was there"]; };
    };
}
