// std::core::integers through std::test: overflow, saturation, floor
// division and bit counts at the edges of i64.
// flags: --test
// args: -q
// expect-out: test result: ok. 5 passed; 0 failed; 0 filtered out
use[std::core::integers];
use[std::core::order];

expr MAX: i64 = 9223372036854775807;
expr MIN: i64 = 0 - 9223372036854775807 - 1;

func test_overflow[] {
    test::check[integers::add_overflows[MAX, 1], "MAX + 1"];
    test::check[!integers::add_overflows[MAX, 0], "MAX + 0"];
    test::check[integers::sub_overflows[MIN, 1], "MIN - 1"];
    test::check[integers::mul_overflows[MAX, 2], "MAX * 2"];
    test::check[!integers::mul_overflows[0 - 3, 3], "-3 * 3"];
}

func test_saturate[] {
    test::eq[integers::sat_add[MAX, 5], MAX];
    test::eq[integers::sat_sub[MIN, 5], MIN];
    test::eq[integers::sat_mul[MIN, 2], MIN];
    test::eq[integers::sat_mul[0 - 4, 5], 0 - 20];
}

expr DA: array[i64, 4] = [7, 0 - 7, 7, 0 - 7];
expr DB: array[i64, 4] = [2, 2, 0 - 2, 0 - 2];
expr FLOOR: array[i64, 4] = [3, 0 - 4, 0 - 4, 3];
expr MODF: array[i64, 4] = [1, 1, 0 - 1, 0 - 1];
expr CEIL: array[i64, 4] = [4, 0 - 3, 0 - 3, 4];

func div_case[i: i64] {
    test::eq[integers::div_floor[DA[i], DB[i]], FLOOR[i]];
    test::eq[integers::mod_floor[DA[i], DB[i]], MODF[i]];
    test::eq[integers::div_ceil[DA[i], DB[i]], CEIL[i]];
}

func test_division[] {
    test::table["signs", 4, div_case];
}

func test_minmax[] {
    test::eq[order::min[3, 0 - 3], 0 - 3];
    test::eq[order::max[3, 0 - 3], 3];
    test::eq[order::clamp[10, 0, 5], 5];
    test::eq[order::clamp[0 - 1, 0, 5], 0];
    test::eq[integers::sign[0 - 9], 0 - 1];
    test::eq[integers::sign[0], 0];
}

func test_bits[] {
    test::eq[integers::popcount[255 as u64], 8];
    test::eq[integers::popcount[0 as u64], 0];
    test::eq[integers::ctz[8 as u64], 3];
    test::eq[integers::clz[1 as u64], 63];
}
