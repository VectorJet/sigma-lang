// A dense match on integer constants dispatches through a jump table
// (book 10.18): holes and shared arms go to the right place, the default
// catches everything outside the table, and a binding default sees the value.
// expect-out: 100 110 120 -1 100 140 -1 -1 140 7 7 8 9 x=500 x=-40 neg:3 neg:0 big:3 big:77 alt:200 alt:220 alt:220 alt:270 alt:-1
use[std::io];

const ALT_A: i64 = 20;
const ALT_B: i64 = 22;
const ALT_C: i64 = 24;
const ALT_D: i64 = 26;
const ALT_E: i64 = 27;

// A dense jump table can have one arm own multiple named constants.
func alt_pick[x: i64] return[i64] {
    return match x {
        ALT_A => 200,
        ALT_B | ALT_C => 220,
        ALT_D => 260,
        ALT_E => 270,
        _ => 0 - 1,
    };
}

func pick[x: i64] return[i64] {
    return match x {
        10 => 100,
        11 => 110,
        12 => 120,
        14 => 140,
        15 => 140,
        _ => 0 - 1,
    };
}

// a hole in the middle shares the default; arms with a shared value keep the first
func pick2[x: i64] return[i64] {
    return match x {
        10 => 100,
        11 => 110,
        12 => 120,
        10 => 999,
        14 => 140,
        15 => 140,
        _ => 0 - 1,
    };
}

func small[x: u8] return[i64] {
    return match x {
        0 => 7,
        1 => 7,
        2 => 8,
        3 => 9,
        _ => 0 - 9,
    };
}

func bind[x: i64] return[i64] {
    return match x {
        0 => 1,
        1 => 2,
        2 => 3,
        3 => 4,
        n => n * 10,
    };
}

func negs[x: i32] return[i64] {
    return match x {
        -2 => 1,
        -1 => 2,
        0 => 0,
        1 => 3,
        _ => 77,
    };
}

func show[v: i64] {
    io::out[v];
}

func main[] {
    io::print[
        pick[10],
        " ",
        pick[11],
        " ",
        pick[12],
        " ",
        pick[13],
        " ",
        pick2[10],
        " ",
        pick2[15],
        " ",
        pick[9],
        " ",
        pick[100000],
        " ",
        pick[14],
        " ",
        small[0],
        " ",
        small[1],
        " ",
        small[2],
        " ",
        small[3],
        " ",
        "x=",
        bind[50],
        " ",
        "x=",
        bind[0 - 4],
        " ",
        "neg:",
        negs[1],
        " ",
        "neg:",
        negs[0],
        " ",
        "big:",
        negs[1],
        " ",
        "big:",
        negs[0 - 9],
        " alt:",
        alt_pick[20],
        " alt:",
        alt_pick[22],
        " alt:",
        alt_pick[24],
        " alt:",
        alt_pick[27],
        " alt:",
        alt_pick[25],
        "\n",
    ];
}
