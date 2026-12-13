// A backend error is reported by sigil through Zork, with the registry's
// book reference like any other diagnostic.
// expect-error: C085
// expect-diag: book: 30.15
func main[] return[i64] {
    @sigil {
        %n = syscall i64 999, i64 1
        ret i64 0
    }
}
