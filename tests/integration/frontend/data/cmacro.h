/* function-like macros and static inline functions for use "x.h"
   (book 26.4.3): the program's calls are compiled by sigcc */
#ifndef CMACRO_H
#define CMACRO_H
#define MAXV(a, b) ((a) > (b) ? (a) : (b))
#define SCALE(x) ((x) * 2.5)
#define LOWBYTE(v) ((v) & 0xff)
#define SHOUT(s) #s
#define UNUSED_MACRO(p) ((p)->field)
struct box { int w; int h; };
static inline int cmacro_twice(int a) { return a * 2; }
static inline double cmacro_half(double x) { return x / 2; }
static inline struct box cmacro_box(int w, int h) { struct box b = { w, h }; return b; }
static inline int cmacro_area(struct box b) { return b.w * b.h; }
#endif
