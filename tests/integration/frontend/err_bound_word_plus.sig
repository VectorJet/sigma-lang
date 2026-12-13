// Arithmetic on a parameter bounded by word is S050 (book 16.2.2 and
// App A's own example: "calling + on T: word").
// expect-error: S050
func join[T: word][a: T, b: T] return[T] {
    return a + b;
}
func main[] {
    expr s = join['a', 'b'];
}
