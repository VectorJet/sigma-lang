// internc (book 26.4.1-26.4.2): C compiled inside the Sigma build by
// sigcc into sigIL; the functions it defines are ordinary callables, typed
// through Section 26.2. Static C functions stay private to the block.
// expect-out: 3421780262 42 2.5
use[std::io];
internc {
    #include <stdint.h>

    static uint32_t step(uint32_t crc) {
        return (crc >> 1) ^ (0xEDB88320u & -(crc & 1));
    }

    uint32_t crc32_update(uint32_t crc, const uint8_t *buf, uint64_t len) {
        crc = ~crc;
        for (uint64_t i = 0; i < len; i++) {
            crc ^= buf[i];
            for (int k = 0; k < 8; k++)
                crc = step(crc);
        }
        return ~crc;
    }

    long answer(int a, int b) { return (long)a * b; }

    double half(double x) { return x / 2; }
}
func main[] {
    expr data = "123456789";
    io::print[crc32_update[0, data.data, data.len], " ", answer[6, 7], " ", half[5.0], "\n"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
