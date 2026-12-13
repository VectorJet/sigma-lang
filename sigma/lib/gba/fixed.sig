// gba/fixed — 24.8 fixed point in an i32: 256 is 1.0. The GBA has no
// floating point. Multiplication and division widen to i64 on the way (the
// result is exact; it traps only if it does not fit an i32).

const ONE: i32 = 256;

func from_int[n: i32] return[i32] {
    return n * 256;
}

func to_int[x: i32] return[i32] {
    return x >> 8;
}

func mul[a: i32, b: i32] return[i32] {
    return ((a as i64 * b as i64) >> 8) as i32;
}

func div[a: i32, b: i32] return[i32] {
    return ((a as i64 * 256) / b as i64) as i32;
}

// sine of an angle given in 256ths of a turn, as 8.8 fixed point (256 = 1.0):
// Bhaskara's approximation, within 0.2% (about 1/256) of the true value
func sin[angle: u32] return[i32] {
    expr a: i32 = (angle & 255) as i32;
    mut x: i32  = a;
    if[a >= 128] {
        set x = a - 128;
    };
    expr p: i32 = x * (128 - x);
    expr v: i32 = 4096 * p / (81920 - 4 * p);
    if[a >= 128] {
        return 0 - v;
    };
    return v;
}

func cos[angle: u32] return[i32] {
    return sin[angle + 64];
}
