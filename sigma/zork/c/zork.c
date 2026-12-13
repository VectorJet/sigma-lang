/* sigma/zork/c/zork.c — see zork.h */
#include "zork.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { WHERE, EXPECTED, ACTUAL, WHY, FIX, NOTE, INSERT, REMOVE, SYMBOL, NFIELD };

static char *frame[NFIELD];
static int nerrors;

static char *
dup(const char *s)
{
	size_t n = strlen(s) + 1;
	char *d = malloc(n);
	if (d)
		memcpy(d, s, n);
	return d;
}

static void
put(int k, const char *text)
{
	free(frame[k]);
	frame[k] = text ? dup(text) : 0;
}

void zork_where(const char *t)    { put(WHERE, t); }
void zork_expected(const char *t) { put(EXPECTED, t); }
void zork_actual(const char *t)   { put(ACTUAL, t); }
void zork_why(const char *t)      { put(WHY, t); }
void zork_fix(const char *t)      { put(FIX, t); }
void zork_note(const char *t)     { put(NOTE, t); }
void zork_insert(const char *t)   { put(INSERT, t); }
void zork_remove(const char *t)   { put(REMOVE, t); }
void zork_symbol(const char *t)   { put(SYMBOL, t); }

void
zork_clear(void)
{
	for (int k = 0; k < NFIELD; k++)
		put(k, 0);
}

int
zork_error_count(void)
{
	return nerrors;
}

static const char *
phase_name(int phase)
{
	switch (phase) {
	case ZORK_LEXER: return "Lexer";
	case ZORK_PARSE: return "Parse";
	case ZORK_SEMANTIC: return "Semantic";
	case ZORK_CODEGEN: return "Codegen";
	case ZORK_DRIVER: return "Driver";
	default: return "Warning";
	}
}

static void
field(FILE *f, const char *s)
{
	fputc('\t', f);
	for (; s && *s; s++) {
		if (*s == '\t')
			fputs("\\t", f);
		else if (*s == '\n')
			fputs("\\n", f);
		else if (*s == '\\')
			fputs("\\\\", f);
		else
			fputc(*s, f);
	}
}

/* one report line for sigc to render */
static int
send(const char *file, int phase, const char *code, const char *path, int line,
     int col, const char *msg)
{
	FILE *f = fopen(file, "a");
	if (!f)
		return 0;
	fprintf(f, "Z2\t%d", phase);
	field(f, code);
	field(f, path);
	fprintf(f, "\t%d\t%d", line, col);
	field(f, msg);
	for (int k = 0; k < NFIELD; k++)
		field(f, frame[k]);
	fputc('\n', f);
	fclose(f);
	return 1;
}

/* the source line `line` of path into buf, or 0 */
static char *
source_line(const char *path, int line, char *buf, size_t n)
{
	FILE *f = path ? fopen(path, "r") : 0;
	if (!f)
		return 0;
	int at = 1;
	char *r = 0;
	while (fgets(buf, (int)n, f)) {
		if (at == line) {
			buf[strcspn(buf, "\r\n")] = 0;
			r = buf;
			break;
		}
		if (strchr(buf, '\n'))
			at++;
	}
	fclose(f);
	return r;
}

static void
row(const char *label, const char *text)
{
	if (text && *text)
		fprintf(stderr, "   = %-5s %s\n", label, text);
}

/* Zork's text form, for a tool run on its own */
static void
render(int phase, const char *code, const char *path, int line, int col, const char *msg)
{
	int warn = code[0] == 'W';
	fprintf(stderr, "[Zork][%s] %s[%s]: %s\n", warn ? "Warning" : phase_name(phase),
	        warn ? "warning" : "error", code, msg);
	if (path && line > 0) {
		char buf[1024];
		fprintf(stderr, "%*s--> %s:%d:%d\n", snprintf(0, 0, "%d", line), "", path, line, col > 0 ? col : 1);
		char *src = source_line(path, line, buf, sizeof buf);
		if (src) {
			int w = snprintf(0, 0, "%d", line) + 1; /* Zork's gutter: " 3 |" */
			fprintf(stderr, "%*s|\n %d | %s\n%*s| %*s^\n%*s|\n", w + 1, "", line, src,
			        w + 1, "", col > 1 ? col - 1 : 0, "", w + 1, "");
		}
	} else if (path) {
		fprintf(stderr, " --> %s\n", path);
	}
	if (frame[WHERE])
		row("where:", frame[WHERE]);
	if (frame[EXPECTED])
		row("expected:", frame[EXPECTED]);
	if (frame[ACTUAL])
		row("found:", frame[ACTUAL]);
	row("note:", frame[NOTE]);
	row("why:", frame[WHY]);
	row("fix:", frame[FIX]);
	fputc('\n', stderr);
}

void
zork_vreport(int phase, const char *code, const char *path, int line, int col,
             const char *fmt, va_list ap)
{
	char msg[2048];
	vsnprintf(msg, sizeof msg, fmt, ap);
	if (code[0] != 'W')
		nerrors++;
	const char *file = getenv("SIGMA_ZORK_REPORTS");
	if (!file || !*file || !send(file, phase, code, path, line, col, msg))
		render(phase, code, path, line, col, msg);
	zork_clear();
}

void
zork_report(int phase, const char *code, const char *path, int line, int col,
            const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	zork_vreport(phase, code, path, line, col, fmt, ap);
	va_end(ap);
}
