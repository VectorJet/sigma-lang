// C habits: a call written with parentheses instead of brackets.
// expect-error: P001
// expect-golden: call_parens.out
use[std::io];
func main[] {
    io::print(1);
}
