// A syntax error inside a generated @ast body is reported, and the nested
// parse leaves the outer parser's error state as it found it: the second
// generator's error is reported too.
// expect-error: P001
// expect-diag: L8, L13
@comptime {
    return @ast {
        func one[] return[i64] { return 1 + ; }
    };
};
@comptime {
    return @ast {
        func two[] return[i64] { return 2 + ; }
    };
};
func main[] {
}
