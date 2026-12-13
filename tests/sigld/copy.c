/* sigld: non-PIC code reading library data directly (stdout, environ):
   linked against libc.so, these become R_*_COPY relocations, and the
   library's aliases (__environ) must reach the copy */
#include <stdio.h>
extern char **environ;
int main(void) {
    fprintf(stdout, "env0=%c out=%d\n", environ[0] ? 'y' : 'n', (int)(stdout != 0));
    return 3;
}
