// test_should_fail_union_field_byte_str.sig — byte does NOT widen into str|null
// The union widening only applies when some branch accepts byte (int or byte).
// A byte value into a str|null field is still a type mismatch (E011) at both
// the store-op-body site (op set[s] = b) and the store-instance site
// (expr[r] = rec[s = kb[0]]).
// expect-error: 1 error[S011]

use[std.io];

store[box] {
    str | null [s];
    vec[byte][kb] size[8];

    declare op[bad()] {
        op set[kb[0]] = 65;
        expr[b] = kb[0];
        op set[s] = b;                 // byte -> str|null -> E011
    };
}

store[rec] {
    str | null [s];
}

store[bag] {
    vec[byte][kb] size[8];

    declare op[bad2()] {
        op set[kb[0]] = 65;
        expr[r] = rec[s = kb[0]];      // byte -> str|null -> E011
    };
}

declare func[main]() return[void] {
    eval box.bad[];
    eval bag.bad2[];
}
