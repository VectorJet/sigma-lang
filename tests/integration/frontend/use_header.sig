// use header (book 26.4.3): a header's prototypes, literal macros, and
// enum constants arrive as Sigma declarations; typedefs map through the
// 26.2 table; a brace list imports names flat.
// expect-out: 42 31 2.5 5 7 5 3.5 1.5
use[std::io];
use header "data/mini.h";
use header "math.h" as m { sqrt };
#[unsafe_ffi]
func main[] {
    io::print[mini::LIMIT, " ", mini::HEXMASK, " ", mini::RATIO, " ", mini::BLUE, " ", mini::labs[0 - 7], " "];
    expr word_text: cstr = "hello";
    io::print[mini::strlen[word_text], " ", sqrt[12.25], " ", m::sqrt[2.25], "\n"];
}
