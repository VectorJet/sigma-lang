// A 40-arm match on a jump table while many string addresses are live in
// registers: the switch dispatch must stay the block's last instruction (a
// reload placed after it never ran, and arm 13 returned garbage on amd64).
// expect-out: message number 2|message number 13|message number 39|other
use[std::io];
func msg[n: i64] return[str] {
    return match n {
        0 => "message number 0",
        1 => "message number 1",
        2 => "message number 2",
        3 => "message number 3",
        4 => "message number 4",
        5 => "message number 5",
        6 => "message number 6",
        7 => "message number 7",
        8 => "message number 8",
        9 => "message number 9",
        10 => "message number 10",
        11 => "message number 11",
        12 => "message number 12",
        13 => "message number 13",
        14 => "message number 14",
        15 => "message number 15",
        16 => "message number 16",
        17 => "message number 17",
        18 => "message number 18",
        19 => "message number 19",
        20 => "message number 20",
        21 => "message number 21",
        22 => "message number 22",
        23 => "message number 23",
        24 => "message number 24",
        25 => "message number 25",
        26 => "message number 26",
        27 => "message number 27",
        28 => "message number 28",
        29 => "message number 29",
        30 => "message number 30",
        31 => "message number 31",
        32 => "message number 32",
        33 => "message number 33",
        34 => "message number 34",
        35 => "message number 35",
        36 => "message number 36",
        37 => "message number 37",
        38 => "message number 38",
        39 => "message number 39",
        _ => "other",
    };
}
func main[] {
    io::print[msg[2], "|", msg[13], "|", msg[39], "|", msg[40], "\n"];
}
