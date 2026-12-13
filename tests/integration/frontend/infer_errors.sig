// Inferred error sets (book 23.4.3): T!_ collects every error a body
// returns or propagates with ?; the union is the function's error type,
// and callers see it. ?T is sugar for T | null.
// expect-out: 3 NotFound Timeout Bad none 9
use[std::io];
errset IOError {
    NotFound;
    Timeout;
}
errset ParseError {
    Bad;
}
func read_n[n: i64] return[i64!IOError] {
    if[n < 0] {
        return Err[IOError.NotFound];
    };
    if[n > 100] {
        return Err[IOError.Timeout];
    };
    return Ok[n];
}
func parse[n: i64] return[i64!_] {
    expr v = read_n[n]?;
    if[v == 7] {
        return Err[ParseError.Bad];
    };
    return Ok[v];
}
func name_of[n: i64] {
    match parse[n] {
        Ok[v] => io::print[v, " "],
        Err[e] => match e {
            NotFound => io::print["NotFound "],
            Timeout => io::print["Timeout "],
            Bad => io::print["Bad "],
        },
    };
}
func maybe[x: i64] return[?i64] {
    if[x > 0] {
        return x;
    };
    return null;
}
func main[] {
    name_of[3];
    name_of[0 - 1];
    name_of[500];
    name_of[7];
    match maybe[0] {
        null => io::print["none "],
        i64[v] => io::print[v, " "],
    };
    match maybe[9] {
        null => io::print["none"],
        i64[v] => io::out[v],
    };
    io::print["\n"];
}
