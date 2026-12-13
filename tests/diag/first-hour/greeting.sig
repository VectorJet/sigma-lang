// A first program: change a name that was declared without mut.
// expect-error: S009
// expect-golden: greeting.out
use[std::io];
func main[] return[i64] {
    expr name = "world";
    set name = "there";
    io::print["hello, ", name, "\n"];
    return 0;
}
