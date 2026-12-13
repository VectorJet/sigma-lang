// One evaluation of about 600 operations fits a module budget of 1000
// (book 21.3; err_s053_budget.sig runs two).
// flags: -Z cte-ops=1000
// expect-exit: 200
func down[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return 1 + down[n - 1];
}
const A: i64 = down[200];
func main[] return[i64] {
    return A;
}
