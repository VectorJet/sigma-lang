// An f-string brace that is never closed is one L018, nothing after it.
// expect-error: L018
// expect-errors: 1
use[std::io];

func main[] return[i64] {
    expr x = 1;
    io::print[f"{x"];
    return 0;
}
