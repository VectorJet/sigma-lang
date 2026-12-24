# Compression

The functions of `std::comp` transform one slice of bytes into another. They do not allocate:
the caller provides the output buffer, and the result is the number of bytes written.

```sigma run title="Compression with gzip"
use[std::io];
use[std::comp::gzip];

func main[] return[i64!_] {
    expr text = "hello hello hello hello hello hello hello hello";
    mut table: array[i64, 65536];
    mut packed: array[u8, 256];
    mut plain: array[u8, 256];

    expr n = gzip::compress[text as slice[u8], packed[..], table[..]]?;
    expr m = gzip::decompress[packed[0 until n], plain[..]]?;
    io::print["smaller: ", n < text.len as i64, ", restored: ", m, " bytes\n"];
    io::print[plain[0 until m] as str == text, "\n"];
    return Ok[0];
}
```

```text expect=0
smaller: true, restored: 47 bytes
true
```

## Formats

| Module | Functions | Format |
|---|---|---|
| `std::comp::gzip` | `compress`, `decompress` | gzip, one member |
| `std::comp::zlib` | `compress`, `decompress` | zlib, as used by PNG, Git, and HTTP |
| `std::comp::zstd` | `compress`, `decompress` | Zstandard, RFC 8878 |
| `std::comp::brotli` | `compress`, `decompress` | Brotli, RFC 7932 |
| `std::comp::xz` | `compress`, `decompress` | `.xz` files with LZMA2 |
| `std::comp::lzma` | `compress`, `decompress` | `.lzma` files |
| `std::comp::bzip2` | `compress`, `decompress` | `.bz2` files |
| `std::comp::snappy` | `compress`, `decompress`, and `_frame` variants | Snappy |
| `std::comp::lz4` | `compress_frame`, `decompress_frame`, and `_block` variants | LZ4 |
| `std::comp::checksum` | `crc32`, `crc32c`, `adler32`, `xxh32`, `xxh64` | checksums |

- If the output buffer is too small, the result is an error and the contents of the buffer
  are unspecified. The compressed form of incompressible data is larger than the input.
- The `table` argument of gzip, zlib, and LZ4 is working memory. Its contents are not
  significant.
- `std::comp::stream` processes the gzip, zlib, and DEFLATE formats incrementally.

## Compression levels and working memory

The encoders of zstd, brotli, xz, lzma, and bzip2 take a level from 1, the fastest, to 9, the
smallest output. A level outside this range is replaced by the nearest valid one.

```sigma run title="Compression with zstd"
use[std::io];
use[std::comp::zstd];

mut work: array[u32, zstd::MIN_WORK];

func main[] return[i64!_] {
    expr text = "hello hello hello hello hello hello hello hello";
    mut packed: array[u8, 256];
    mut plain: array[u8, 256];

    expr n = zstd::compress[text as slice[u8], packed[..], work[..], 3]?;
    expr m = zstd::decompress[packed[0 until n], plain[..]]?;
    io::print["smaller: ", n < text.len as i64, ", restored: ", m, " bytes\n"];
    io::print[plain[0 until m] as str == text, "\n"];
    return Ok[0];
}
```

```text expect=0
smaller: true, restored: 47 bytes
true
```

Working memory is a `mut slice[u32]`:

| Module | `compress` | `decompress` |
|---|---|---|
| `zstd`, `xz`, `lzma` | at least `MIN_WORK` entries | none |
| `brotli`, `bzip2` | at least `MIN_WORK` entries | `DECODE_WORK` entries |
| `snappy` | at least `MIN_WORK` entries; no level | none |

- `work_len[n]` is the number of entries with which an encoder searches the complete input of
  `n` bytes for repetitions. With fewer entries it searches a shorter window. For bzip2 the
  function also takes the level.
- `max_compressed_len[n]` is an output size that is sufficient for every input of `n` bytes.
  For framed Snappy it is `max_frame_len[n]`.
- The output buffer of `decompress` must hold the complete output.
- zstd frames that require a dictionary and xz filters other than LZMA2 are rejected.

A checksum detects accidental changes. The detection of deliberate changes requires a
[cryptographic hash](crypto.md).
