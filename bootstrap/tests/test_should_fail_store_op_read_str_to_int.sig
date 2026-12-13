// Negative test: expr[x] = lst[i] reads resolve store vec element types, so a
// str element read into a local then written to an int vec element must fail
// with E011 (store-field-aware read -> local -> write chain).
// expect-error: 1 error[S011]

use[std.io];

store[bag] {
    vec[str][names] size[4];
    vec[int][nums] size[4];

    declare op[bad()] {
        expr[x] = names[0];
        op set[nums[0]] = x;
    };
}

declare func[main] {
    halt;
}
