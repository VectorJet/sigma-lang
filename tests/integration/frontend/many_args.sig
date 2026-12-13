// Calls with more arguments than any fixed table: a 65-argument call at
// run time and at compile time, a generator with 34 parameters, and a
// tensor of rank 65.
// expect-out: 64 64 7
use[std::io];
func last[a0: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64, a7: i64, a8: i64, a9: i64, a10: i64, a11: i64, a12: i64, a13: i64, a14: i64, a15: i64, a16: i64, a17: i64, a18: i64, a19: i64, a20: i64, a21: i64, a22: i64, a23: i64, a24: i64, a25: i64, a26: i64, a27: i64, a28: i64, a29: i64, a30: i64, a31: i64, a32: i64, a33: i64, a34: i64, a35: i64, a36: i64, a37: i64, a38: i64, a39: i64, a40: i64, a41: i64, a42: i64, a43: i64, a44: i64, a45: i64, a46: i64, a47: i64, a48: i64, a49: i64, a50: i64, a51: i64, a52: i64, a53: i64, a54: i64, a55: i64, a56: i64, a57: i64, a58: i64, a59: i64, a60: i64, a61: i64, a62: i64, a63: i64, a64: i64] return[i64] {
    return a64;
}
const C: i64 = last[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64];
store rec {
    k: i64;
}
@comptime func getter[f0: str, f1: str, f2: str, f3: str, f4: str, f5: str, f6: str, f7: str, f8: str, f9: str, f10: str, f11: str, f12: str, f13: str, f14: str, f15: str, f16: str, f17: str, f18: str, f19: str, f20: str, f21: str, f22: str, f23: str, f24: str, f25: str, f26: str, f27: str, f28: str, f29: str, f30: str, f31: str, f32: str, f33: str] return[expr] {
    return @ast {
        func get_(f33)[r: rec] return[i64] { return r.(f33); }
    };
}
@comptime {
    getter["x0", "x1", "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x16", "x17", "x18", "x19", "x20", "x21", "x22", "x23", "x24", "x25", "x26", "x27", "x28", "x29", "x30", "x31", "x32", "k"];
};
func main[] {
    io::print[
        last[
            0,
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
            9,
            10,
            11,
            12,
            13,
            14,
            15,
            16,
            17,
            18,
            19,
            20,
            21,
            22,
            23,
            24,
            25,
            26,
            27,
            28,
            29,
            30,
            31,
            32,
            33,
            34,
            35,
            36,
            37,
            38,
            39,
            40,
            41,
            42,
            43,
            44,
            45,
            46,
            47,
            48,
            49,
            50,
            51,
            52,
            53,
            54,
            55,
            56,
            57,
            58,
            59,
            60,
            61,
            62,
            63,
            64,
        ],
        " ",
        C,
        " ",
        get_k[rec[k = 7]],
    ];
    expr z: array[i64, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1];
    expr t = z as tensor[i64, rank=65, dims=[1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]];
    io::print["\n"];
}
