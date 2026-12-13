// One mistake: the returned name is undefined, so the return type cannot be
// deduced. The return-type report is a follow-on; sem_err's TY_ERROR poisoning
// must suppress it.
// expect-error: C020
// expect-errors: 1
func f[] return[num] {
    return missing;
}
func main[] { }
