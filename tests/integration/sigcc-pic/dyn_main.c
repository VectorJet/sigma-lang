/* Dynamic link: reads libc's environ through the GOT, calls puts through
 * the PLT, and uses tls_lib.c's thread-local. */
extern char **environ;
int puts(const char *);
extern _Thread_local long counter;
long bump(long);
int main(void) { counter = 1; long r = bump(4); puts(environ[0] ? "env" : "noenv"); return r == 9 ? 0 : 1; }
