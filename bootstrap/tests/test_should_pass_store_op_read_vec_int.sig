// Positive test: expr[x] = lst[i] reads resolve store vec[int] element types.
// 10 read into x, x + 5 = 15 written to the int field, returned and printed.
// expect-out-raw: 15

use[std.io];

store[bag] {
    vec[int][nums] size[4];
    int[acc];

    declare op[init()] {
        op set[nums[0]] = 10;
    };

    declare op[get()] {
        expr[x] = nums[0];
        op set[acc] = x + 5;
        expr[r] = acc;
        r
    };
}

declare func[main] {
    eval bag.init[];
    expr[v] = bag.get[];
    eval io.out[int][v];
}
