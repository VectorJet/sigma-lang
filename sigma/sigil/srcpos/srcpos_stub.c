/* Stage 0 of build/sigil: srcpos.sig needs sigc, and sigc needs a sigil,
 * so the first sigil is linked with this stand-in. It accepts every `file`
 * and `loc` directive and knows no positions, so reports point at the sigIL
 * as they did before the directives existed. */
#include "srcpos.h"

void srcpos_reset(void) {}
void srcpos_fn_begin(void) {}
int64_t srcpos_file(int64_t id, int64_t text) { (void)id; (void)text; return SP_OK; }
int64_t srcpos_loc(int64_t id, int64_t line, int64_t col) { (void)id; (void)line; (void)col; return SP_OK; }
int64_t srcpos_file_id(int64_t which) { (void)which; return 0; }
int64_t srcpos_file_path(int64_t id) { (void)id; return 0; }
int64_t srcpos_path(int64_t which) { (void)which; return 0; }
int64_t srcpos_line(int64_t which) { (void)which; return 0; }
int64_t srcpos_col(int64_t which) { (void)which; return 0; }
