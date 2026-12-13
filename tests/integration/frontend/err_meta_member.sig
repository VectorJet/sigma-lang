// A num parameter accepts only members of num (book 3.3.3): S050.
// expect-error: S050
func twice[x: num] return[num] {
    return x + x;
}
func main[] {
    expr s = twice["no"];
}
