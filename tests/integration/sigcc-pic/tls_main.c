/* Uses another object's thread-local (initial-exec TLS through the GOT),
 * data (GOT) and functions (PLT); exits 0 when every value is right. */
extern _Thread_local long counter;
extern long table[4];
extern long (*bump_ptr)(long);
long bump(long);
int run(void) {
  counter = 10;
  long r = bump(2);           /* counter 12, hidden 2 -> 14 */
  r += bump_ptr(1);           /* counter 13, hidden 3 -> 16 */
  r += table[3] + counter;    /* 4 + 13 */
  return r == 47 ? 0 : 1;
}
int main(void) { return run(); }
