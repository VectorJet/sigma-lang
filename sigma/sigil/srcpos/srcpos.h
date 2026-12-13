/* sigIL `file`/`loc` directives: Sigma source positions (book 29.3.1).
 *
 * The table and the checks are Sigma (srcpos/srcpos.sig, exported with the
 * C ABI). Stage 0 of the build links srcpos_stub.c instead, which accepts
 * the directives and records nothing; see the root Makefile. */
#ifndef SIGIL_SRCPOS_H
#define SIGIL_SRCPOS_H

#include <stdint.h>

/* srcpos_file results */
enum { SP_OK, SP_BAD_ID, SP_REDECLARED, SP_BAD_PATH, SP_FULL, SP_BAD_ESCAPE };
/* srcpos_loc results (0 is SP_OK) */
enum { SP_NO_FILE = 1, SP_BAD_LINE = 2 };

#define SRCPOS_MAXFILE 4096

/* `which`: 0 = the current statement, 1 = the function's first */
void srcpos_reset(void);
void srcpos_fn_begin(void);
int64_t srcpos_file(int64_t id, int64_t text);  /* text: the quoted token */
int64_t srcpos_loc(int64_t id, int64_t line, int64_t col);
int64_t srcpos_file_id(int64_t which);
int64_t srcpos_file_path(int64_t id);            /* a char *, or 0 */
int64_t srcpos_path(int64_t which);              /* a char *, or 0 */
int64_t srcpos_line(int64_t which);
int64_t srcpos_col(int64_t which);

#endif
