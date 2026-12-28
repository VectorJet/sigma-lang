/* gen OUT RECORDS: the CSV file csv.{c,rs,sig} read. The same bytes on every
 * machine. id,name,region,cents,quantity,note; one note in eight is quoted
 * and holds a comma and a doubled quote. */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
static uint64_t s = 42;
static uint64_t next(void) {
    uint64_t z = (s += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}
int main(int argc, char **argv) {
    static const char *first[] = {"Ada", "Grace", "Edsger", "Barbara", "Donald", "Tony", "Frances", "Ken"};
    static const char *last[] = {"Lovelace", "Hopper", "Dijkstra", "Liskov", "Knuth", "Hoare", "Allen", "Thompson"};
    static const char *note[] = {"on time", "late", "returned", "gift wrap", "", "second attempt", "paid"};
    if (argc < 3) return 2;
    FILE *f = fopen(argv[1], "wb");
    long n = atol(argv[2]);
    if (!f) return 1;
    fputs("id,name,region,cents,quantity,note\n", f);
    for (long i = 1; i <= n; i++) {
        uint64_t r = next();
        fprintf(f, "%ld,%s %s,%d,%d,%d,", i, first[r & 7], last[(r >> 3) & 7], (int)((r >> 6) % 50),
                (int)((r >> 12) % 1000000), (int)((r >> 40) % 99) + 1);
        if (((r >> 50) & 7) == 0) fputs("\"left at door, \"\"back\"\" side\"\n", f);
        else fprintf(f, "%s\n", note[(r >> 53) % 7]);
    }
    return fclose(f) != 0;
}
