// C layout in Sigma (book 26.4.3, 26.5): store[union] puts every field at
// offset 0 and sizes to its largest member, and store[enum, W] tags with a
// declared backing integer so an imported C enum keeps its width.
// expect-out: 4 8 1 8
// expect-out: 108 108
// expect-out: 51308 200 1 g1
use[std::io];

store[union] Word {
    mut i: i32;
    mut c: array[u8, 4];
}

store[union] Wide {
    b: u8;
    l: i64;
}

store[enum, u8] Level {
    LOW_L;
    MID_L;
    HIGH_L;
}

store[enum, i64] Big {
    ONE_B;
    TWO_B;
}

func main[] {
    io::print[sizeof(Word), " ", sizeof(Wide), " ", sizeof(Level), " ", sizeof(Big), "\n"];
    // the members overlap: the array's bytes are the integer's
    mut w = Word[i = 108];
    io::print[w.c[0], " ", w.i, "\n"];
    set w.c[1] = 200;
    io::print[w.i, " ", w.c[1], " "];
    // the tag is one byte wide, so the enum store is one byte
    expr lv = Level.MID_L;
    io::print[lv.tag, " "];
    match lv {
        Level.LOW_L => io::print["l0"],
        Level.MID_L => io::print["g1"],
        Level.HIGH_L => io::print["h2"],
    };
    io::print["\n"];
}
