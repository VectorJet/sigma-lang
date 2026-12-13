/* sigma/zork/c/zork.h — Zork for the toolchain's C programs (sigil, sigcc).
 *
 * The same protocol the compiler uses (sigma/zork, book ch. 23): a reporter
 * fills the frame (where, expected, actual, why, fix, note, insert, remove,
 * symbol),
 * then zork_report() sends it. Under sigc, which names a report file in
 * SIGMA_ZORK_REPORTS, each report is one line of that file and sigc renders
 * it through its own Zork, with the registry, grouping and summary every
 * other report gets. Run on its own, the tool prints Zork's format itself.
 *
 * The report line (fields tab-separated; tab, newline and backslash escaped):
 *   Z2 phase code path line col msg where expected actual why fix note insert remove symbol
 * (a Z1 line, which ends at remove, is still read)
 */
#ifndef SIGMA_ZORK_H
#define SIGMA_ZORK_H

enum {
	ZORK_LEXER = 1,
	ZORK_PARSE = 2,
	ZORK_SEMANTIC = 3,
	ZORK_CODEGEN = 4,
	ZORK_DRIVER = 5,
	ZORK_WARNING = 6,
};

void zork_where(const char *text);
void zork_expected(const char *text);
void zork_actual(const char *text);
void zork_why(const char *text);
void zork_fix(const char *text);
void zork_note(const char *text);
void zork_insert(const char *text);
void zork_remove(const char *text);
void zork_symbol(const char *text);
void zork_clear(void);

/* report the frame with code ("C084") and a printf message at path:line:col
 * (path 0 or line 0: no location); clears the frame */
void zork_report(int phase, const char *code, const char *path, int line, int col,
                 const char *fmt, ...);
/* the same, with a va_list */
#include <stdarg.h>
void zork_vreport(int phase, const char *code, const char *path, int line, int col,
                  const char *fmt, va_list ap);

int zork_error_count(void);

#endif
