// test_should_fail_store_inst_compound_first_str.sig — first-field compound on str
// A store instance whose FIRST field uses a compound op on a str-typed field is
// now parsed as a store instance (previously |= / &= / ^= / <<= / >>= weren't
// recognized at the first-field position, so the construct fell through to
// member-access parsing). The compound then fails the E004 numeric-target check,
// matching a compound at any other field position.
// expect-error: 1 error[S004]

use[std.io];

store[point] {
    str[s];
}

declare func[main]() return[void] {
    expr[p] = point[s |= 8];
}
