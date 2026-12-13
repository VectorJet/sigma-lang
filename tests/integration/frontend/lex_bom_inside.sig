// a byte order mark past the start: L017 (book 28.7).
// expect-error: L017
// expect-errors: 1
// expect-diag: lex_bom_inside.sig:7:21
// expect-diag: BYTE ORDER MARK
func main[] return[i64] {
    expr a: i64 = 1;﻿
    return 0;
}
