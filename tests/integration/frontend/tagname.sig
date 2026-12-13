// @tagName (book 22.5): the variant name of an enum, errset or union
// value; a widened errset value keeps its name.
// expect-out: OutOfMemory NotFound NotFound Bad null
// expect-out: i64
// expect-out: Timeout NotFound Timeout
use[std::io];
use[std::core::errors];
errset Small { NotFound; Timeout; }
store[enum] Lex {
    Unterminated[at: i64];
    Bad[c: i64];
}
func pick[n: i64] return[errors::CoreError] {
    if[n == 0] { return errors::CoreError.OutOfMemory; };
    return errors::CoreError.NotFound;
}
errset Big { Denied; NotFound; Timeout; }
func widen[s: Small] return[Big] { return s; }
func name_of[E][e: E] return[str] { return @tagName[e]; }
func main[] return[i64] {
    expr a = pick[0];
    expr b = pick[1];
    expr s: Small = Small.NotFound;
    expr l = Lex.Bad[7];
    mut u: i64 | null = null;
    io::println[[@tagName[a], " ", @tagName[b], " ", @tagName[s], " ", @tagName[l], " ", @tagName[u]]];
    set u = 3;
    io::println[[@tagName[u]]];
    expr w = widen[Small.Timeout];
    io::println[[@tagName[w], " ", name_of[Small.NotFound], " ", name_of[w]]];
    return 0;
}
