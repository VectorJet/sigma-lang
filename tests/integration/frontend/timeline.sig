// A timeline (book 18.3) runs exactly its entries, in order; an entry
// listed twice runs twice; a hook it does not list runs around main.
// expect-out: init
// expect-out: hook before
// expect-out: main
// expect-out: report
// expect-out: report
use[std::io];
func init[] {
    io::out["init\n"];
}
func report[] {
    io::out["report\n"];
}
func tracer[] -> before[main] {
    io::out["hook before\n"];
}
func main[] {
    io::out["main\n"];
}
timeline {
    init[];
    main[];
    report[];
    report[];
}
