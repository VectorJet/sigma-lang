// A constant whose value names another constant sizes a store's array
// (book 2.2.5.4), whichever of the three is declared first.
// expect-out: 8 10 9 3 7
use[std::io];
const A: i64 = 4;
const B: i64 = A * 2;
store After {
    mut xs: array[i64, B];
}
store Before {
    mut xs: array[i64, D];
    mut ys: array[u8, E];
}
const E: i64 = D - 1;
const D: i64 = C * 2;
const C: i64 = 5;
const ROWS: i64 = 3;
const COLS: i64 = ROWS + A;
store Grid {
    mut cells: array[array[i64, COLS], ROWS];
}
func main[] {
    mut a: After;
    mut b: Before;
    mut g: Grid;
    set a.xs[7]        = 1;
    set b.xs[9]        = 1;
    set g.cells[2][6]  = 1;
    io::print[a.xs.len, " ", b.xs.len, " ", b.ys.len, " ", g.cells.len, " ", g.cells[2].len, "\n"];
}
