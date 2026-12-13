// expect-out-raw: 10009007505000

use[std.io];

declare func[classify_score(score[num], is_vip[num])] return[num] {
    mut expr[res] = 0;
    match[score] {
        [90..100] if [is_vip == 1] { op set[res] = 1000; };
        [90..100]                  { op set[res] = 900; };
        [50..89]  if [score >= 75] { op set[res] = 750; };
        [50..89]                   { op set[res] = 500; };
        []                         { op set[res] = 0; };
    };
    res
}

declare func[main]() return[void] {
    eval io.out[int][classify_score[95, 1]];
    eval io.out[int][classify_score[95, 0]];
    eval io.out[int][classify_score[80, 0]];
    eval io.out[int][classify_score[60, 0]];
    eval io.out[int][classify_score[40, 0]];
}
