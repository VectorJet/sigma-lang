#define N 10
#define NEG (-N * 2)
#define PI 3.14159
#define MSG "hi\n"
#define MAX(a,b) ((a)>(b)?(a):(b))
#define NOTCONST stdin
typedef struct { int a; char b; double c[3]; } P;
struct L { struct L *next; unsigned f:3; int g:5; long v; };
union U { int i; float f; };
enum E { A, B = 5, C };
typedef enum E E2;
typedef long double LD;
struct HasLD { long double x; };
extern int g;
static inline int sq(int x) { return x*x; }
int printf(const char *, ...);
void (*cb)(int, struct L *);
_Thread_local int tl;
struct Fwd;
struct Fwd *mk(void);
long double ldf(long double);
#define A1 (-10)
#define A3 (-10 * 2)
#define A5 (1 << 40)
#define A6 0xFFFFFFFF
#define A7 (~0)
#define SQ(x) ((x) * (x))
#define LOG(fmt, ...) printf(fmt, __VA_ARGS__)
#define EMPTY
#define __HIDDEN 1
#undef NOTCONST
