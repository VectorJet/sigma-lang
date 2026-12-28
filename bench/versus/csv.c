/* csv FILE: read the file, take every field apart (RFC 4180 quoting), add
 * cents * quantity up by region. Prints: ns records total note_bytes. */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include "clock.h"

typedef struct { const uint8_t *p; size_t n, pos; uint8_t *buf; size_t len; } reader;

/* the next field into buf; 1 when the record goes on */
static int field(reader *r) {
    size_t i = r->pos, k = 0;
    if (i < r->n && r->p[i] == '"') {
        i++;
        while (i < r->n) {
            uint8_t c = r->p[i++];
            if (c == '"') {
                if (i < r->n && r->p[i] == '"') i++;
                else break;
            }
            if (k == 4096) abort();
            r->buf[k++] = c;
        }
    } else {
        while (i < r->n && r->p[i] != ',' && r->p[i] != '\n') {
            if (k == 4096) abort();
            r->buf[k++] = r->p[i++];
        }
    }
    r->len = k;
    int more = i < r->n && r->p[i] == ',';
    r->pos = i + 1;
    return more;
}
static int64_t number(const reader *r) {
    int64_t v = 0;
    for (size_t i = 0; i < r->len; i++) {
        if (r->buf[i] < '0' || r->buf[i] > '9') abort();
        v = v * 10 + (r->buf[i] - '0');
    }
    return v;
}
int main(int argc, char **argv) {
    if (argc < 2) return 2;
    int64_t t0 = nanos();
    FILE *f = fopen(argv[1], "rb");
    if (!f) return 1;
    fseek(f, 0, SEEK_END);
    size_t n = ftell(f);
    rewind(f);
    uint8_t *p = malloc(n), buf[4096];
    if (!p || fread(p, 1, n, f) != n) return 1;
    fclose(f);
    reader r = {p, n, 0, buf, 0};
    int64_t region[50] = {0}, records = 0, notes = 0;
    while (field(&r)) {}
    while (r.pos < r.n) {
        int64_t v[6] = {0};
        int k = 0, more;
        do {
            more = field(&r);
            if (k >= 6) abort();
            if (k == 0 || (k >= 2 && k <= 4)) v[k] = number(&r);
            if (k == 5) notes += r.len;
            k++;
        } while (more);
        if (v[2] >= 50) abort();
        region[v[2]] += v[3] * v[4];
        records++;
    }
    int64_t sum = 0;
    for (int i = 0; i < 50; i++) sum += region[i] * (i + 1);
    int64_t ns = nanos() - t0;
    printf("%lld %lld %lld %lld\n", (long long)ns, (long long)records, (long long)sum, (long long)notes);
}
