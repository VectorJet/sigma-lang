// return[num] is fixed by the first return; a later return of another
// type is an ambiguous return type (S047).
// expect-error: S047
func mixed[b: bool] return[num] {
    if[b] {
        return 1;
    };
    return 2.5;
}
func main[] {
    expr v = mixed[true];
}
