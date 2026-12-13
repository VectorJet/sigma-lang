// == and != on enums and errsets whose variants carry no payload compare
// the variants (book 6.5, 10.2): backed and unbacked enums, errsets from
// an Err binding, values passed through functions.
// expect-exit: 0
store[enum] Color { Red; Green; Blue; }
store[enum, u8] Level { Low = 1; High = 200; }
errset Fail { Missing; Denied; }

func pick[i: i64] return[Color] {
    if[i == 0] { return Color.Red; };
    if[i == 1] { return Color.Green; };
    return Color.Blue;
}

func open[ok: bool] return[i64!Fail] {
    if[ok] { return Ok[1]; };
    return Err[Fail.Denied];
}

func main[] return[i64] {
    mut bad: i64 = 0;
    if[!(pick[0] == Color.Red)] { set bad += 1; };
    if[pick[1] == Color.Red] { set bad += 2; };
    if[!(pick[2] != Color.Green)] { set bad += 4; };
    expr a = pick[2];
    expr b = Color.Blue;
    if[a != b] { set bad += 8; };
    expr hi = Level.High;
    if[hi == Level.Low || !(hi == Level.High)] { set bad += 16; };
    match open[false] {
        Ok[x] => { set bad += 32; },
        Err[e] => {
            if[e != Fail.Denied || e == Fail.Missing] { set bad += 64; };
        },
    };
    return bad;
}
