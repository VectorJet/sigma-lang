// A function that mutates state is impure and cannot run at compile time
// (S054).
// expect-error: S054
mut hits: i64 = 0;
func counted[x: i64] return[i64] {
    set hits += 1;
    return x;
}
const C: i64 = counted[2];
func main[] {
}
