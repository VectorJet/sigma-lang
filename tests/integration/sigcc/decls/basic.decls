sigcc-decls 1 target=amd64
struct $1 size=32 align=8
  field a i32 0
  field b char 4
  field c arr(3,f64) 8
end
typedef P struct($1)
struct L size=24 align=8
  field next ptr(struct(L)) 0
  field f u32 8 bits 0 3
  field g i32 8 bits 3 5
  field v i64 16
end
union U size=4 align=4
  field i i32 0
  field f f32 0
end
enum E u32
enumconst A enum(E) 0
enumconst B enum(E) 5
enumconst C enum(E) 6
typedef E2 enum(E)
skip typedef LD longdouble
skip struct HasLD longdouble
var g i32
func sq fn(i32,i32) static inline def
func printf fn(i32,ptr(char),...)
var cb ptr(fn(void,i32,ptr(struct(L)))) def
skip var tl tls
struct Fwd opaque
func mk fn(ptr(struct(Fwd)))
skip func ldf longdouble
const N int 10
macro N obj 10
const NEG int -20
macro NEG obj (-N * 2)
const PI f64 3.14159
macro PI obj 3.14159
const MSG str "hi\x0a"
macro MSG obj "hi\n"
macro MAX fn(a,b) ((a)>(b)?(a):(b))
const A1 int -10
macro A1 obj (-10)
const A3 int -20
macro A3 obj (-10 * 2)
const A5 int 1099511627776
macro A5 obj (1 << 40)
const A6 int 4294967295
macro A6 obj 0xFFFFFFFF
const A7 int -1
macro A7 obj (~0)
macro SQ fn(x) ((x) * (x))
macro LOG fn(fmt,...) printf(fmt, __VA_ARGS__)
macro EMPTY obj
