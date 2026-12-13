// Guard continues on success and exits through its required failure block.
// expect-out: 4 0
// expect-out: 9
// expect-out: 01
// expect-out: 1
// expect-out: 3
use[std::io];

mut checks: i64 = 0;

func check_once[] return[bool] {
    set checks += 1;
    return true;
}

func positive[x: i64] return[i64] {
    guard[x > 0] else {
        return 0;
    };
    return x + 1;
}

func main[] {
    io::print[positive[3], " ", positive[-3], "\n"];

    mut total: i64 = 0;
    over[i = 0 to 5] {
        guard[i % 2 == 1] else {
            continue;
        };
        set total += i;
    };
    io::print[total, "\n"];

    limit[k = 0][k < 4][k += 1] {
        guard[k < 2] else {
            break;
        };
        io::out[k];
    };
    io::out["\n"];

    guard[check_once[]] else {
        halt;
    };
    io::print[checks, "\n"];

    mut seen: i64 = 0;
    over[j = 0 to 3] {
        match j {
            1 => guard[j != 1] else {
                continue;
            },
            _ => set seen += 1,
        };
    };
    io::print[seen, "\n"];
}
