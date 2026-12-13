// Positive test: compound bitwise ops on a store vec[int] field inside a
// store op body compile and run correctly. 10 | 5 = 15.
// expect-out-raw: 15

use[std.io];

store[bag] {
    vec[int][nums] size[4];

    declare op[init()] {
        op set[nums[0]] = 10;
    };

    declare op[bump()] {
        op set[nums[0]] |= 5;
    };

    declare op[get()] {
        expr[r] = nums[0];
        r
    };
}

declare func[main] {
    eval bag.init[];
    eval bag.bump[];
    expr[x] = bag.get[];
    eval io.out[int][x];
}
