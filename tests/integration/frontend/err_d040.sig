// A header that cannot be found or preprocessed is D040 (book 26.4.3).
// expect-error: D040
use header "no_such_header_sigma.h";
func main[] {
}
