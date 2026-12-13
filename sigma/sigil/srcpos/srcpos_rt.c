/* The runtime hooks a freestanding Sigma object calls, for the Sigma parts
 * of sigil (srcpos.sig). A trap in them is a bug in sigil: report it as
 * E035 like any other broken invariant. */
#include "../all.h"

void
__sigma_panic_at(int64_t code, int64_t v1, int64_t v2, char *path, int64_t pos)
{
	die_(path ? path : "?", "Sigma code in sigil trapped: R%03d (values %lld, %lld) at line %lld, column %lld",
		(int)code, (long long)v1, (long long)v2,
		(long long)(pos >> 24), (long long)(pos & 0xffffff));
}

/* the hooks sigil's own `chk` lowering calls */
#define HOOK(name, what) \
	void name(void) { die_("srcpos.sig", "Sigma code in sigil failed a %s check", what); }
HOOK(__panic_align, "alignment")
HOOK(__panic_bounds, "bounds")
HOOK(__panic_null, "null")
HOOK(__panic_range, "range")
HOOK(__panic_union, "union tag")
