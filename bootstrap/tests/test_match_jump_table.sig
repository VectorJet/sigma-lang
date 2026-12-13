// expect-out-raw: 100200200400500999

use[std.io];

declare func[test_jt(val[num])] return[num] {
    mut expr[res] = 0;
    match[val] {
        [1]     { op set[res] = 100; };
        [2, 3]  { op set[res] = 200; };
        [4]     { op set[res] = 400; };
        [5]     { op set[res] = 500; };
        []      { op set[res] = 999; };
    };
    res
}

declare func[main]() return[void] {
    eval io.out[int][test_jt[1]];
    eval io.out[int][test_jt[2]];
    eval io.out[int][test_jt[3]];
    eval io.out[int][test_jt[4]];
    eval io.out[int][test_jt[5]];
    eval io.out[int][test_jt[99]];
}
