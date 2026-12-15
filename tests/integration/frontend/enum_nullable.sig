// A nominal enum and an errset are each one member of a union, so a value of
// the enum widens to enum|null and to an error-set union (book 12.6, 23.5).
// expect-out: some none 21 0 0
use[std::io];
store[enum] Color {
    Red;
    Green;
}
errset Small {
    Bad;
}
errset Large {
    Worse;
}
func pick[f: bool] return[Color | null] {
    if[f] {
        return Color.Red;
    };
    return null;
}
func main[] return[i64] {
    mut n: i64 = 0;
    match pick[true] {
        null => io::print["none "],
        c => {
            io::print["some "];
            set n += 10;
        },
    };
    match pick[false] {
        null => io::print["none "],
        c => io::print["some "],
    };
    expr s: Small = Bad;
    expr u: Small | Large = s;
    expr v: Color | null = Color.Green;
    io::print[n + 11, " ", u.tag, " ", v.tag, "\n"];
    return 0;
}
