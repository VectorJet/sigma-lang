// '::' after something that is not a module is C064 (book 18.5.1): a
// store's static is reached with '.'.
// expect-error: C064
store counter {
    const START: i64 = 3;
}
func main[] return[i64] {
    return counter::START;
}
