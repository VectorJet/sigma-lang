// A C header name is written into #include "name" for sigcc: a quote in it
// would add C of its own, so it is D040 (docs/security/AUDIT.md).
// expect-error: D040
use header "a\"b.h";
func main[] {
}
