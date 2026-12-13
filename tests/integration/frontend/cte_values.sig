// Compile-time values beyond integers (book 21.1, 21.3): exact f64
// arithmetic, str values (len, indexing, equality), store instances and
// their fields, union constants and match on them, match on integers, and
// as between ints and floats; results materialize as literals (21.5).
// expect-out: 3.75 42 Hi 5 105 7 22 120 3 true 0.1
use[std::io];
store pt {
    x: i64;
    y: i64;
}
store[enum] shape {
    Circle[i64];
    Rect[i64, i64];
}
pure func halfsum[a: f64, b: f64] return[f64] {
    return (a + b) / 2.0;
}
pure func fact[n: i64] return[i64] {
    return match n {
        0 => 1,
        _ => n * fact[n - 1],
    };
}
pure func greet[] return[str] {
    return "Hi";
}
pure func mid[p: pt] return[i64] {
    return p.x + p.y;
}
pure func mk[] return[pt] {
    return pt[x = 3, y = 4];
}
pure func area[s: shape] return[i64] {
    return match s {
        Circle[r] => 3 * r * r,
        Rect[w, h] => w * h,
    };
}
pure func is_hi[s: str] return[bool] {
    return match s {
        "Hi" => true,
        _ => false,
    };
}
const A: f64 = halfsum[2.5, 5.0];
const B: i64 = mid[pt[x = 40, y = 2]];
const S: str = greet[];
const L: i64 = S.len as i64 + 3;
const I: i64 = S[1] as i64;
const P: pt = mk[];
const C: i64 = area[shape.Rect[2, 11]];
const F: i64 = fact[5];
const T: i64 = (A as i64) * 1;
const H: bool = is_hi[S];
const D: f64 = 0.1;
func main[] {
    io::print[A, " ", B, " ", S, " ", L, " ", I, " ", P.x + P.y, " ", C, " ", F, " ", T, " ", H, " ", D, "\n"];
}
