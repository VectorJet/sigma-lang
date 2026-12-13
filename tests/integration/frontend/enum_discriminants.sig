// Explicit and implicit enum discriminants are values, not variant ordinals.
// expect-out: 40 41 50 51
// expect-out: 0 2 -1 1000
// expect-out: 1 1 2 2 2 16 288 289
// expect-out: 41 30
// expect-out: 51
// expect-out: -1
use[std::io];
store[enum] Status {
    Pending = BASE;
    Running;
    Complete = BASE + 10;
    Failed;
}
const BASE: i64 = 40;
store[enum] Tagged {
    Idle = 3;
    Data[i64] = 19;
}
store[enum] Wide {
    Negative = 0 - 1;
    Small = 2;
    Large = 1000;
}
const WIDE_SIZE: u64 = sizeof(Wide);
store[enum, i8] SignedByte {
    Minimum = -128;
    Maximum = 127;
}
store[enum, u16] CMode {
    First = 0x120;
    Second;
}
store[enum] SmallMode {
    A = 2;
    B = 3;
}
store[enum] LargeMode {
    A = 20;
    B = 30;
}
mut global_status: Status = Status.Failed;
func status_roundtrip[s: Status] return[Status] {
    expr local = s;
    return local;
}
func widen_mode[m: SmallMode] return[LargeMode] {
    return m;
}
func code[s: Status] return[i64] {
    return match s {
        Pending => BASE,
        Running => BASE + 1,
        Complete => BASE + 10,
        Failed => BASE + 11,
    };
}
func payload[e: Tagged] return[i64] {
    return match e {
        Idle => 0,
        Data[x] => x,
    };
}
func wide_code[e: Wide] return[i64] {
    return match e {
        Negative => -1,
        Small => 2,
        Large => 1000,
    };
}
func c_code[e: CMode] return[i64] {
    return match e {
        First => 0x120,
        Second => 0x121,
    };
}
func main[] {
    io::print[
        code[Status.Pending],
        " ",
        code[Status.Running],
        " ",
        code[Status.Complete],
        " ",
        code[Status.Failed],
        "\n",
        payload[Tagged.Idle],
        " ",
        payload[Tagged.Data[2]],
        " ",
        wide_code[Wide.Negative],
        " ",
        wide_code[Wide.Large],
        "\n",
        sizeof(Status),
        " ",
        sizeof(SignedByte),
        " ",
        sizeof(Wide),
        " ",
        WIDE_SIZE,
        " ",
        sizeof(CMode),
        " ",
        sizeof(Tagged),
        " ",
        c_code[CMode.First],
        " ",
        c_code[CMode.Second],
        "\n",
    ];
    expr status = status_roundtrip[Status.Running];
    expr mapped = widen_mode[SmallMode.B];
    io::print[status.tag, " ", mapped.tag, "\n", global_status.tag, "\n", Wide.Negative.tag, "\n"];
}
