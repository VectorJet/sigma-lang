/* sigld: a static glibc program (TLS, IFUNC string functions, errno, libm);
   tests/harness/sigld.sig links it with crt objects from the target gcc, plain and
   as a static PIE, and compares its output with a gcc-linked build */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include <math.h>
__thread int tv = 5;
static __thread char tb[64];
int cmp(const void*a,const void*b){return *(int*)a-*(int*)b;}
int main(int c,char**v){
  char *s = malloc(100); strcpy(s,"hello"); strcat(s," world");
  int a[5]={5,3,1,4,2}; qsort(a,5,sizeof(int),cmp);
  errno = 0; FILE*f=fopen("/nonexistent","r");
  tv += 2; tb[3]='x';
  printf("%s %zu %d%d%d %d %d %c %.3f\n", s, strlen(s), a[0],a[2],a[4], f==NULL&&errno==ENOENT, tv, tb[3], sqrt((double)c+1));
  return 7;
}
