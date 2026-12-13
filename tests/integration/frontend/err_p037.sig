// An extension's pattern is read by the real parser: a literal token it
// does not find is P037 (book 22.17).
// expect-error: P037
syntax stmt unless "[" cond: expr "]" body: block => unless_impl;
@comptime func unless_impl[cond: expr, body: code] return[expr] {
    return @ast {
        if[!(cond)] {
            body;
        };
    };
}
func main[] {
    unless(1 > 2) {
    };
}
