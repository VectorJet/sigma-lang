# std::comp

Allocation-free compression building blocks and wire codecs. Slice APIs use
caller-owned byte slices; incremental IO APIs use caller-owned history/chunk
buffers and the `std::io` reader/writer interfaces. Errors are reported as
`error::CompError`.

## Current modules

| Module | Contents |
|---|---|
| `error` | `CompError` and `describe` |
| `checksum` | CRC-32/IEEE, CRC-32C/Castagnoli, CRC-64, Adler-32, XXH32 and XXH64 |
| `lz4` | Raw LZ4 block encode/decode and a bounded LZ4 frame profile |
| `bitstream` | Slice-backed and pull/push IO bit readers/writers for DEFLATE |
| `huffman` | Canonical Huffman table construction and symbol decoding |
| `deflate` | RFC 1951 stored/fixed/dynamic decoding and fixed-Huffman LZ77 encoding |
| `inflate` | The table-driven block decoder both forms of `deflate` share; of no use outside |
| `gzip` | RFC 1952 single-member encode/decode, optional headers and CRC/size checks |
| `zlib` | RFC 1950 encode/decode, FCHECK, CINFO window and Adler-32 validation |
| `zstd` | RFC 8878 frames, both ways, with content checksums |
| `brotli` | RFC 7932, both ways |
| `xz` | `.xz` files over LZMA2, both ways |
| `lzma` | `.lzma` files, both ways, and the coder `xz` uses |
| `bzip2` | `.bz2` files, both ways |
| `snappy` | Raw Snappy blocks and the framed format, both ways |
| `stream` | Bounded one-shot adapters and incremental std::io reader/writer bridges |

Shared by the codecs and of no use outside: `wire` (loads, stores, match
copies), `bitsink` (bit writer), `prefix` (length-limited code lengths) and
`matcher` (the LZ77 match finder of zstd, brotli, xz and lzma) and its `fast`, `greedy` and `rows`, `tree`
(the one of the xz and lzma encoders' higher levels).

## zstd, brotli, xz, lzma, bzip2 and snappy

| Decode | Encode | Work to decode | Least work to encode |
|---|---|---|---|
| `zstd::decompress[src, dst]` | `zstd::compress[src, dst, work, level]` | none | `zstd::MIN_WORK` |
| `brotli::decompress[src, dst, work]` | `brotli::compress[src, dst, work, level]` | `brotli::DECODE_WORK` | `brotli::MIN_WORK` |
| `xz::decompress[src, dst]` | `xz::compress[src, dst, work, level]` | none | `xz::MIN_WORK` |
| `lzma::decompress[src, dst]` | `lzma::compress[src, dst, work, level]` | none | `lzma::MIN_WORK` |
| `bzip2::decompress[src, dst, work]` | `bzip2::compress[src, dst, work, level]` | `bzip2::DECODE_WORK` | `bzip2::MIN_WORK` |
| `snappy::decompress[src, dst]` | `snappy::compress[src, dst, work]` | none | `snappy::MIN_WORK` |
| `snappy::decompress_frame[src, dst]` | `snappy::compress_frame[src, dst, work]` | none | `snappy::MIN_WORK` |

- All return the number of bytes written or `Err[CompError]`. `work` is a
  `mut slice[u32]` and its contents do not matter, before or after.
- `level` is 1 (fast) to 9 (small); anything outside is brought inside.
- `max_compressed_len[n]` (`max_frame_len` for framed Snappy) is a `dst` that
  can never be too small. `work_len` says how much work lets an encoder look
  back over all of the input; with less it uses a shorter window.
- `dst` has to hold the whole output. It is also the history window, so a
  decoder needs no other. After an error its contents are undefined.
- Several zstd frames, xz streams or bzip2 streams in a row decode as one.
- `UnsupportedVersion` answers xz filters other than LZMA2 (BCJ, Delta) and
  bzip2's "randomised" blocks; `InvalidDictionary`, zstd frames that need a
  dictionary.
- The brotli encoder never refers to the static dictionary, which costs it
  some size on short texts. The decoder knows all of it.
- There are no `std::io` adapters for these yet.

## LZ4 API

`lz4::decompress_block[src, dst]` decodes one raw LZ4 block without scratch
storage. `lz4::compress_block[src, dst, table]` uses a caller-provided hash
table of at least 4096 `i64` entries. Both return the number of bytes written
or `Err[CompError]`; neither allocates.

`lz4::compress_frame[src, dst, table]` writes a standard LZ4 frame for one
input block of at most 64 KiB. It includes the content size and XXH32 content
checksum, and stores the block uncompressed when compression would not save
space. The destination must hold the raw-block worst case plus the 19-byte
frame prefix and 8-byte end/checksum trailer. `lz4::decompress_frame[src, dst]`
accepts the matching descriptor
(version 01, independent 64 KiB blocks, content size and content checksum),
including frames containing multiple independent blocks. Other descriptor
features (dictionary IDs and block checksums, for example) are rejected with
`UnsupportedVersion` rather than being silently ignored.

## Design constraints

- No hidden heap allocation. The raw decoder has no history allocation; the
  encoder's hash table is explicit scratch owned by the caller.
- Public entry points are safe and use `mode[functional]`.
- The LZ4 frame API is intentionally bounded to its documented 64 KiB block
  profile. Larger block-size descriptors and dictionary support are not
  implemented yet.
- `checksum` is shared wire-format plumbing, not a cryptographic API. XXH is
  a fast non-cryptographic hash and must not be used for authentication.
- `bitstream::Reader` and `Writer` read/write up to 24 bits per operation,
  least-significant bit first, with explicit byte alignment. `StreamReader`
  refills a 1 KiB buffer from `std::io::reader`; `StreamWriter` buffers 1 KiB
  of encoded bytes for `std::io::writer` and preserves bit continuity across
  successive DEFLATE blocks.
- `huffman::Huffman` uses canonical counts and symbol order, not a large
  pre-expanded lookup table. Oversubscribed and empty alphabets are rejected;
  incomplete alphabets are retained for formats that permit them.
- `inflate` decodes with a 10-bit root table for literals and lengths and an
  8-bit one for distances, with subtables for longer codes, from 64-bit loads.
  Near the ends of its buffers it takes one symbol at a time.
- `StreamReader` never asks its source for more while it holds enough bits.
- `StreamOutput` works its checksums out when it writes, over the whole window;
  `deflate::stream_output_with` says which, `stream_output_new` keeps both.
- `deflate::decompress` accepts a raw RFC 1951 stream. `inflate` is the lower
  level used by wrappers when the compressed byte boundary is needed. The
  destination itself is the history window, so callers must provide enough
  output capacity for the complete uncompressed stream. `deflate::compress`
  emits one final fixed-Huffman block using a greedy 3-byte hash probe and a
  caller-provided 4096-entry `i64` table. It is a compact fast encoder, not an
  optimal parser, and does not yet emit stored/dynamic-Huffman blocks.
- `gzip::decompress` handles one member and rejects trailing members/data;
  concatenated-member iteration is not implemented yet. Header text fields are
  skipped, not decoded into metadata. `zlib::decompress` rejects FDICT because
  a preset-dictionary API is not implemented yet. `gzip::compress` and
  `zlib::compress` wrap the fixed-Huffman encoder and write the standard
  checksums/trailers; gzip metadata fields are omitted.
- `stream::deflate_decompress_io`, `zlib_decompress_io` and `gzip_decompress_io`
  decode directly from a reader to a writer. They retain a 1 KiB compressed
  refill buffer and a caller-provided 32 KiB history window; decompressed
  output is flushed as the window advances. The gzip/zlib checksum is checked
  after output has been written, so callers should treat the sink as untrusted
  until the function returns `Ok`.
- `stream::deflate_compress_io`, `zlib_compress_io` and `gzip_compress_io`
  encode reader input directly to a writer using two equal, non-empty
  caller-provided chunks plus a 4096-entry `i64` hash table. A one-chunk
  lookahead sets BFINAL correctly. Each chunk becomes an independent fixed-
  Huffman block, so LZ77 matches do not cross chunk boundaries. Larger chunks
  improve match opportunities; smaller chunks reduce caller memory. Compressed
  bytes are emitted through a 1 KiB writer buffer; neither complete input nor
  complete output is staged.
- The shorter `stream::deflate_decompress`, `zlib_decompress`,
  `gzip_decompress`, and corresponding `*_compress` functions remain
  caller-scratch one-shot adapters for convenience. They are not incremental.
- `http::encoding::decode_response_body` handles one already-framed HTTP
  representation coding (`gzip`, zlib-wrapped `deflate` or `zstd`) into caller
  storage; `decode_response_body_with` takes work and so can decode `br` too.
  It is explicit rather than automatically negotiated by `http::client`.
  Stacked codings must be applied in reverse order with successive buffers.

## Verification

`tests/integration/libsig-unit/comp_checksum_test.sig` checks known checksum
vectors. `comp_lz4_test.sig` covers literal blocks, round trips, a raw-block
vector emitted by liblz4, malformed blocks, caller-scratch validation,
multi-block frame decoding, frame checksums and the empty-frame edge case.
`comp_bitstream_test.sig`, `comp_deflate_test.sig`, `comp_wrappers_test.sig`,
`comp_stream_test.sig`, `comp_stream_io_test.sig` and `comp_inflate_test.sig` exercise the forward
bitstream, canonical Huffman,
stored/fixed/dynamic DEFLATE, the fixed-Huffman encoder, gzip/zlib wrappers,
optional gzip headers, bounded one-shot adapters, and incremental reader/
writer bridges over multi-block inputs. Streaming encoder output is checked by
the separate slice decoders and the streaming decoders. One-shot encoder output
was also decoded by Python's standard zlib/gzip modules; fixtures were
generated by those modules. `comp_zstd_test.sig`, `comp_brotli_test.sig`,
`comp_xz_test.sig`, `comp_bzip2_test.sig` and `comp_snappy_test.sig` decode
files made by the reference encoders, take them through every truncation,
every single-bit error and every `dst` that is too small, and make round
trips. `http_compression_test.sig` exercises HTTP
Content-Encoding dispatch.
The normal `tools/tasks/fe-unit.sigs` suite discovers the libsig unit tests.
