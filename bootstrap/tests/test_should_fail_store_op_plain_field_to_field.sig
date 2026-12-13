// Negative test: plain op set where the VALUE is another store field of a
// mismatched type — op set[nums[0]] = msg (str field into vec[int] element)
// must fail with E011 (value side resolves store fields too).
// expect-error: 1 error[S011]

use[std.io];

store[bag] {
    vec[int][nums] size[4];
    str[msg];

    declare op[bad()] {
        op set[nums[0]] = msg;
    };
}

declare func[main] {
    halt;
}
