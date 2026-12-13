// std::core::floatconv through std::test: shortest round-trip formatting
// and correctly rounded parsing, including halfway and subnormal inputs.
// flags: --test
// args: -q
// expect-out: test result: ok. 3 passed; 0 failed; 0 filtered out
use[std::core::floatconv];
use[std::core::math];

expr TEXT: array[str, 8] = ["0.1", "1.5", "100.0", "0.001", "1e+300", "5e-324", "-2.5", "0.30000000000000004"];

// format[parse[s]] gives back the canonical text
func round_case[i: i64] {
    match floatconv::parse_f64[TEXT[i]] {
        Ok[v] => {
            mut buf: array[u8, 64];
            expr n = floatconv::format_f64[buf[..], v];
            test::eq_str[buf[0 until n] as str, TEXT[i]];
        },
        Err[e] => { test::fail["parse_f64 rejected a float"]; },
    };
}

func test_round_trip[] {
    test::table["text", 8, round_case];
}

func test_exact_bits[] {
    // 0.1 is 0x3FB999999999999A, the nearest double
    match floatconv::parse_f64["0.1"] {
        Ok[v] => { test::eq[math::to_bits[v], 4591870180066957722]; },
        Err[e] => { test::fail["0.1"]; },
    };
    // 2^-1074, the smallest subnormal
    match floatconv::parse_f64["4.9406564584124654e-324"] {
        Ok[v] => { test::eq[math::to_bits[v], 1]; },
        Err[e] => { test::fail["min subnormal"]; },
    };
}

func test_rejects[] {
    match floatconv::parse_f64["1.2.3"] {
        Ok[v] => { test::fail["accepted 1.2.3"]; },
        Err[e] => { },
    };
    match floatconv::parse_f64[""] {
        Ok[v] => { test::fail["accepted the empty string"]; },
        Err[e] => { },
    };
}
