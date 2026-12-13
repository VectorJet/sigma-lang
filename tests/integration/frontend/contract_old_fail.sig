// A postcondition with old[] that fails stops with R011.
// expect-exit: 11
store counter {
    mut value: i64;
    post[self.value > old[self.value]]
    op shrink[self: counter] {
        set self.value -= 1;
    }
}
func main[] {
    mut c = counter[value = 5];
    c.shrink[];
}
