/* Defines thread-locals (one static), data and a function pointer that
 * tls_main.c / dyn_main.c use from another object (sigcc -c -fPIC). */
_Thread_local long counter = 5;
static _Thread_local int hidden;
long table[4] = {1, 2, 3, 4};
long bump(long n) { hidden += (int)n; counter += n; return counter + hidden; }
long (*bump_ptr)(long) = bump;
