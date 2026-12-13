// The frozen stage-0 compiler's smoke program (tests/harness/examples.sig,
// min-host): guard, continue, comptime and loop updates; it exits 40.
comptime func odd_sum[n: i64] return[i64] {
    mut acc: i64 = 0;
    over[i = 0 to n] {
        guard[i % 2 != 0] else {
            continue;
        };
        set acc += i;
    };
    return acc;
}

const ct_sum: i64 = odd_sum[10];

func positive[x: i64] return[i64] {
    guard[x > 0] else {
        return 0;
    };
    return x;
}

func main[] return[i64] {
    mut total: i64 = 0;
    limit[i = 0][i < 6][i += 1] {
        if[i % 2 == 0] {
            continue;
        };
        set total += i;
    };
    over[j = 0 to 5] {
        guard[j % 2 == 0] else {
            continue;
        };
        set total += j;
    };
    limit[k = 0][k < 5][k += 1] {
        guard[k < 2] else {
            break;
        };
    };
    return positive[total + ct_sum];
}
