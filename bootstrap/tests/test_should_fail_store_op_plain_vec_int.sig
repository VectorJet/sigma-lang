// Negative test: plain (non-compound) op set on a store vec[int] element with
// a str value must fail with E011 (parity with main's store-field check).
// expect-error: 1 error[S011]

use[std.io];

store[bag] {
    vec[int][nums] size[4];

    declare op[bad()] {
        op set[nums[0]] = "x";
    };
}

declare func[main] {
    halt;
}
