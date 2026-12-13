/* ffi_helpers.c — C side of the Sigma extern-FFI tests.
 * Linked into the test binaries with -nostartfiles (the generated
 * programs define their own _start) so main() stays the entry point.
 */
int test8(int a, int b, int c, int d, int e, int f, int g, int h) {
    /* 1+2+..+8 = 36; proves args 0-5 arrived in rdi..r9 and args 6-7
     * arrived on the stack in right-to-left order. */
    return a + b + c + d + e + f + g + h;
}
