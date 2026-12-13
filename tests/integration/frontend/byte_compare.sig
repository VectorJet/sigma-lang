// A str element is a u8: it compares with a byte literal b'+' (book 4.3);
// against a char it is S004 with that hint.
// expect-out: yes
use[std::io];
func plus[text: str, i: i64] return[bool] {
    return text[i] == b'+';
}
func main[] {
    if[plus["a+b", 1]] {
        io::out["yes\n"];
    };
}
