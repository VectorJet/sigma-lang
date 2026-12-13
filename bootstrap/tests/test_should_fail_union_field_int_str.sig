// test_should_fail_union_field_int_str.sig — int does NOT truncate into str|null
// The byte-truncation rule only applies to unions with a byte branch; an int
// value into a str|null field is still a type mismatch (E011) at both the
// store-op-body site (op set[s] = 65) and the store-instance site
// (expr[r] = rec[s = 65]).
// expect-error: 1 error[S011]

use[std.io];

store[box] {
    str | null [s];

    declare op[bad()] {
        op set[s] = 65;                // int -> str|null -> E011
    };
}

store[rec] {
    str | null [s];
}

store[bag] {
    declare op[bad2()] {
        expr[r] = rec[s = 65];         // int -> str|null (instance site) -> E011
    };
}

declare func[main]() return[void] {
    eval box.bad[];
    eval bag.bad2[];
}
