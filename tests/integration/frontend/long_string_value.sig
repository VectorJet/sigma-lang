// a """...""" string's value is what lies between the triple quotes (book 4.5):
// no quote of the delimiters is part of it, a newline inside is kept, and
// escapes are decoded as in "..."
// expect-out: [ab] 2
// expect-out: [one
// expect-out: two"] 8
// expect-out: [tab	x] 5
// expect-out: [k
// expect-out: v] 3
use[std::io];
use[std::core::strings];

const K: str = """k
v""";

func main[] return[i64] {
    expr a = """ab""";
    io::print["[", a, "] ", strings::len[a], "\n"];
    expr b = """one
two\"""";
    io::print["[", b, "] ", strings::len[b], "\n"];
    expr c = """tab\tx""";
    io::print["[", c, "] ", strings::len[c], "\n"];
    io::print["[", K, "] ", strings::len[K], "\n"];
    return 0;
}
