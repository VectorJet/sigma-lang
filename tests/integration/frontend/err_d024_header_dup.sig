// A name two headers export, imported bare from both, is D024 (book
// 18.5.5): glibc's WIFEXITED is in stdlib.h and sys/wait.h. The report names
// both modules and the qualified calls that pick one.
// expect-error: D024
use "sys/wait.h" { WIFEXITED };
use "stdlib.h" { WIFEXITED };
func main[] {
}
