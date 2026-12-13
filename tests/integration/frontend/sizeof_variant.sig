// A variant is a value of its enum, not a type: sizeof(tok.Num) is S006
// in checking, not a late C051.
// expect-error: S006
store[enum] tok { Num[i64]; Eof; }
func main[] return[i64] {
    return sizeof(tok.Num) as i64;
}
