// std::num::prng: SplitMix64, xoshiro256** and PCG32 reference streams.
// flags: --test
// args: -q
// expect-out: test result: ok. 4 passed; 0 failed; 0 filtered out
use[std::num::prng];

func test_splitmix[] {
    mut s = prng::splitmix64_new[1234567];
    test::check[s.next_u64[] == 6457827717110365317, "6457827717110365317"];
    test::check[s.next_u64[] == 3203168211198807973, "3203168211198807973"];
}

func test_xoshiro[] {
    mut r = prng::from_state[1, 2, 3, 4];
    test::check[r.next_u64[] == 11520, "11520"];
    test::check[r.next_u64[] == 0, "0"];
    test::check[r.next_u64[] == 1509978240, "1509978240"];
    test::check[r.next_u64[] == 1215971899390074240, "1215971899390074240"];
}

func test_pcg32[] {
    mut p = prng::pcg32_new[42, 54];
    test::eq[p.next_u32[] as i64, 0xa15c02b7 as i64];
    test::eq[p.next_u32[] as i64, 0x7b47f409 as i64];
    test::eq[p.next_u32[] as i64, 0xba1d3330 as i64];
}

func test_helpers[] {
    mut r = prng::new[7];
    mut s = prng::new[7];
    test::check[r.next_u64[] == s.next_u64[], "same seed"];
    over[i = 0 until 1000] {
        expr d = r.below[6];
        test::check[d < 6, "below"];
        expr v = r.range_i64[-3, 3];
        test::check[v >= -3 && v <= 3, "range"];
        expr f = r.next_f64[];
        test::check[f >= 0.0 && f < 1.0, "f64"];
    };
    mut xs: array[i64, 10] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
    r.shuffle_i64[xs[..]];
    mut sum = 0;
    over[i = 0 until 10] { set sum += xs[i]; };
    test::eq[sum, 45];
    r.jump[];
}
