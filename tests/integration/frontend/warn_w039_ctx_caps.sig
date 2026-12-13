// A misspelled constant binds; the warning names it.
// expect-warn: W039
// expect-diag: 'RDE' binds a new name
// expect-diag: fix:  Check the spelling of 'RDE'
// expect-exit: 1
const RED: i64 = 1;
func main[] return[i64] {
    expr x: i64 = 2;
    match x {
        RDE => return 1,
    };
}
