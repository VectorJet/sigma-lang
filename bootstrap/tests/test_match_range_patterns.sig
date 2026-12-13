// expect-out-raw: 123499

use[std.io];

declare func[categorize_age(age[num])] return[num] {
    mut expr[res] = 0;
    match[age] {
        [0..12]   { op set[res] = 1; };
        [13..19]  { op set[res] = 2; };
        [20..64]  { op set[res] = 3; };
        [65..120] { op set[res] = 4; };
        []        { op set[res] = 99; };
    };
    res
}

declare func[main]() return[void] {
    eval io.out[int][categorize_age[5]];
    eval io.out[int][categorize_age[15]];
    eval io.out[int][categorize_age[30]];
    eval io.out[int][categorize_age[70]];
    eval io.out[int][categorize_age[150]];
}
