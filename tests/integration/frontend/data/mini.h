/* a small header for use header (book 26.4.3) */
#ifndef MINI_H
#define MINI_H
#include <stddef.h>
#define LIMIT 42
#define HEXMASK 0x1fU
#define RATIO 2.5
#define SQUARE(x) ((x) * (x))
typedef long mini_long;
typedef mini_long mini_count;
enum mini_color { RED, GREEN = 4, BLUE };
size_t strlen(const char *s);
mini_count labs(mini_count v);
static inline int mini_helper(int a) { return a + 1; }
struct mini_box { int w; int h; };
int mini_area(struct mini_box b);
#endif
