// no_panic: a contract is checked at run time (book 17.9.3): S121.
// expect-error: S121
@profile[no_panic]
func f[a: u32] return[u32]
pre[a > 0]
{
    return a;
}
func main[] {
}
