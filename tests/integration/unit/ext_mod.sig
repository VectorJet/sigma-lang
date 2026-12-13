// A module under test (external tests: ext_mod_test.sig). It is also a test
// root of its own with one inline test.
// flags: --test
// expect-out-raw: ok   inline\ntest result: ok. 1 passed; 0 failed; 0 filtered out\n
export func area[w: i64, h: i64] return[i64] { return w * h; }
private func hidden[] return[i64] { return 1; }

@test["inline"] {
    test::eq[hidden[] + area[1, 1], 2];
}
