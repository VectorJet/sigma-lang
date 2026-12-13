// no_recursion: two profiled functions that call each other (book 17.9.3): S122.
// expect-error: S122
@profile[no_recursion]
func ping[n: u32] return[u32] {
    if[n == 0] {
        return 0;
    };
    return pong[n -% 1];
}
@profile[no_recursion]
func pong[n: u32] return[u32] {
    return ping[n];
}
func main[] {
}
