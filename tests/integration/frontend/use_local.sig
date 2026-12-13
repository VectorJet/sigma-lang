// A use inside a block binds its names to the end of that block (book
// 18.5.7): module items and namespaces, a module the file never imports at
// the top, and the variants of an enum or error set, by name or glob.
// expect-exit: 0
store[enum] Color { Red; Green; Blue; }
errset Fail { Missing; Denied; }

func twice[x: i64] return[i64] {
    return x + x;
}

func local_item[] return[i64] {
    use[twice from tests::integration::frontend::mods::mathx];
    return twice[4];
}

func local_alias[] return[i64] {
    use[scaled from tests::integration::frontend::mods::mathx as sc];
    return sc[3];
}

func local_ns[] return[i64] {
    use[tests::integration::frontend::mods::mathx as mx];
    return mx::twice[5];
}

func pick[i: i64] return[Color] {
    use[Red, Green from Color];
    if[i == 0] { return Red; };
    if[i == 1] { return Green; };
    return Color.Blue;
}

func pick_all[i: i64] return[Color] {
    use[* from Color];
    if[i == 0] { return Red; };
    if[i == 1] { return Green; };
    return Blue;
}

func name_of[c: Color] return[i64] {
    use[* from Color];
    match c {
        Red => { return 1; },
        Green => { return 2; },
        Blue => { return 3; },
    };
}

func fails[ok: bool] return[i64!Fail] {
    use[Denied as no from Fail];
    if[ok] { return Ok[1]; };
    return Err[no];
}

// a block use shadows an outer local, an inner block's use shadows an outer
// use, and a later local shadows a use, as `expr` bindings shadow each other
func shadowing[] return[i64] {
    expr Red   = 7;
    mut r: i64 = 0;
    {
        use[Red from Color];
        if[Red == Color.Red] { set r += 1; };
        {
            use[Green as Red from Color];
            if[Red == Color.Green] { set r += 2; };
        };
        if[Red == Color.Red] { set r += 4; };
        expr Red = 9;
        if[Red == 9] { set r += 8; };
    };
    {
        use[* from Color];
        use[Blue as Green from Color];
        if[Green == Color.Blue] { set r += 16; };
    };
    if[Red == 7] { set r += 32; };
    return r;
}

func main[] return[i64] {
    mut bad: i64 = 0;
    if[local_item[] != 8] { set bad += 1; };
    if[twice[4] != 8] { set bad += 2; };
    if[local_alias[] != 30] { set bad += 4; };
    if[local_ns[] != 10] { set bad += 8; };
    if[pick[0] != Color.Red || pick[1] != Color.Green || pick[2] != Color.Blue] { set bad += 16; };
    if[pick_all[1] != Color.Green || pick_all[2] != Color.Blue] { set bad += 32; };
    if[name_of[Color.Green] != 2 || name_of[Color.Blue] != 3] { set bad += 64; };
    {
        use[* from Color];
        if[pick[0] != Red] { set bad += 128; };
    };
    if[shadowing[] != 63] { set bad += 1024; };
    match fails[false] {
        Ok[x] => { set bad += 256; },
        Err[e] => { if[e != Fail.Denied] { set bad += 512; }; },
    };
    return bad;
}
