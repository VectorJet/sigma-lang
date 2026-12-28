/* unpack gz|gz4k|zst|zst4k FILE SIZE: unpack a file of SIZE bytes when open.
 * gz and zst from memory to memory; the 4k ones read the file 4096 bytes at
 * a time and hand out 4096 at a time. zlib and libzstd. Prints: ns bytes. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <zlib.h>
#include <zstd.h>
#include "clock.h"

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    size_t size = atoll(argv[3]), total = 0;
    int zst = !strncmp(argv[1], "zst", 3), chunks = strstr(argv[1], "4k") != 0;
    int fd = open(argv[2], O_RDONLY);
    if (fd < 0) return 1;
    int64_t t0;
    if (!chunks) {
        size_t n = lseek(fd, 0, SEEK_END);
        lseek(fd, 0, SEEK_SET);
        unsigned char *src = malloc(n), *dst = malloc(size);
        if (read(fd, src, n) != (ssize_t)n) return 1;
        memset(dst, 1, size);
        t0 = nanos();
        if (zst) {
            total = ZSTD_decompress(dst, size, src, n);
            if (ZSTD_isError(total)) return 1;
        } else {
            z_stream z = {0};
            if (inflateInit2(&z, 31) != Z_OK) return 1;
            z.next_in = src; z.avail_in = n; z.next_out = dst; z.avail_out = size;
            if (inflate(&z, Z_FINISH) != Z_STREAM_END) return 1;
            total = z.total_out;
            inflateEnd(&z);
        }
    } else {
        static unsigned char in[4096], out[4096];
        ssize_t got;
        t0 = nanos();
        if (zst) {
            ZSTD_DCtx *d = ZSTD_createDCtx();
            size_t r = 1;
            while (r != 0 && (got = read(fd, in, sizeof in)) > 0) {
                ZSTD_inBuffer i = {in, got, 0};
                ZSTD_outBuffer o;
                do {
                    o = (ZSTD_outBuffer){out, sizeof out, 0};
                    r = ZSTD_decompressStream(d, &o, &i);
                    if (ZSTD_isError(r)) return 1;
                    total += o.pos;
                } while (r != 0 && (i.pos < i.size || o.pos == o.size));
            }
            if (r != 0) return 1;
            ZSTD_freeDCtx(d);
        } else {
            z_stream z = {0};
            int r = Z_OK;
            if (inflateInit2(&z, 31) != Z_OK) return 1;
            while (r != Z_STREAM_END && (got = read(fd, in, sizeof in)) > 0) {
                z.next_in = in; z.avail_in = got;
                do {
                    z.next_out = out; z.avail_out = sizeof out;
                    r = inflate(&z, Z_NO_FLUSH);
                    if (r != Z_OK && r != Z_STREAM_END && r != Z_BUF_ERROR) return 1;
                    total += sizeof out - z.avail_out;
                } while (z.avail_out == 0);
            }
            if (r != Z_STREAM_END) return 1;
            inflateEnd(&z);
        }
    }
    int64_t ns = nanos() - t0;
    printf("%lld %zu\n", (long long)ns, total);
    return total != size;
}
