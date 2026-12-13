// An unsafe block does not lift the effect level: an isolated function
// still cannot write a mutable global inside it (S054).
// expect-error: S054
mut hits: i64 = 0;
isolated func f[] {
    @unsafe {
        set hits += 1;
    };
}
func main[] {
}
