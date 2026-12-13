#include "all.h"
#include "tv.h"

/* The data definitions of the file, for the evaluator of SIGIL_VALIDATE
 * (tveval.c): a load from a data object that holds no store of the run
 * reads what the object was defined with (a function the evaluator runs
 * before the definition is read sees hash bytes, as for memory outside
 * the file). Each object has a 64 KiB window at tv_symaddr; refs in it
 * hold the address of the symbol they name. */

typedef struct DObj DObj;
struct DObj {
	uint64_t base;
	uchar *b;
	uint n;
	DObj *next;
};

enum { NDHash = 4096, NDMax = 1 << 16 };

static DObj *dtab[NDHash], *cur;

TvSpace tv_sp;

void
tv_space(void)
{
	if (tv_sp.ptr)
		return;
	if (T.ptrsz == 4)
		tv_sp = (TvSpace){0x70000000, 0x10000000, 0x10000000, 0xfff,
			0x20000000, 0x30000000, 4};
	else
		tv_sp = (TvSpace){0x7f0000000000ull, 0x100000000ull,
			0x100000000000ull, 0xffffff, 0x200000000000ull,
			0x300000000000ull, 8};
}

uint64_t
tv_symaddr(uint32_t id, int thr)
{
	tv_space();
	return tv_sp.sym + ((tv_mix(thr != 0, id) & tv_sp.symmask) << 16);
}

static void
put(uint64_t x, int n)
{
	int k;

	for (k = 0; k < n; k++) {
		if (cur->n == NDMax)
			return;
		cur->b[cur->n++] = x >> 8*k;
	}
}

void
tv_data(Dat *d)
{
	uint h;
	int64_t k;

	if (!tv_enabled())
		return;
	switch (d->type) {
	case DStart:
		cur = emalloc(sizeof *cur);
		cur->base = tv_symaddr(intern(d->name), d->lnk && d->lnk->thread);
		cur->b = emalloc(NDMax);
		h = (cur->base >> 16) & (NDHash - 1);
		cur->next = dtab[h];
		dtab[h] = cur;
		return;
	case DEnd:
		cur = 0;
		return;
	default:
		break;
	}
	if (!cur)
		return;
	if (d->type == DZ) {
		for (k = 0; k < d->u.num; k++)
			put(0, 1);
		return;
	}
	if (d->isstr) {
		char *s = d->u.str;
		/* a "..." item: the bytes between the quotes, as written */
		if (*s == '"')
			s++;
		for (; *s && *s != '"'; s++) {
			if (*s == '\\' && s[1]) {
				s++;
				switch (*s) {
				case 'n': put('\n', 1); break;
				case 't': put('\t', 1); break;
				default:
					if (*s >= '0' && *s <= '7') {  /* \NNN, as gas */
						int v = 0, n = 0;
						for (; n < 3 && *s >= '0' && *s <= '7'; n++, s++)
							v = v*8 + (*s - '0');
						s--;
						put(v, 1);
					} else
						put(*s, 1);
				}
				continue;
			}
			put((uchar)*s, 1);
		}
		return;
	}
	k = (int[]){[DB] = 1, [DH] = 2, [DW] = 4, [DL] = 8, [DO] = 16}[d->type];
	if (d->isref) {
		put(tv_symaddr(intern(d->u.ref.name), 0) + d->u.ref.off, k);
		return;
	}
	put(d->u.num, k > 8 ? 8 : k);
	if (k > 8)
		put(d->u.num < 0 ? -1 : 0, 8);
}

/* the defined byte at a, or -1 */
int
tv_databyte(uint64_t a)
{
	DObj *o;

	if (a < tv_sp.sym)
		return -1;
	for (o = dtab[(a >> 16) & (NDHash - 1)]; o; o = o->next)
		if (a - o->base < o->n)
			return o->b[a - o->base];
	return -1;
}
