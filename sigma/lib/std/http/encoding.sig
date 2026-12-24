/*
 * std/http/encoding — decode HTTP representation Content-Encoding.
 *
 * HTTP message framing (Content-Length / Transfer-Encoding) is handled by
 * std::http::codec first. This layer then decodes the representation bytes:
 * gzip is RFC 1952; HTTP "deflate" is the zlib-wrapped RFC 1951 form; zstd is
 * RFC 8878 and br, Brotli, RFC 7932. The decoded bytes are written to a
 * caller-owned destination slice.
 */

mode[functional];

use[std::core::strings];
use[std::comp::brotli];
use[std::comp::error];
use[std::comp::gzip];
use[std::comp::zlib];
use[std::comp::zstd];
use[std::http::codec];

private func trim_ows[s: str] return[str] {
    mut first: u64 = 0;
    mut last       = s.len;
    limit[first < last && (s[first] == 32 || s[first] == 9)][first += 1] {};
    limit[last > first && (s[last - 1] == 32 || s[last - 1] == 9)] {
        set last -= 1;
    };
    return s[first until last];
}

/*
 * Decode one Content-Encoding token from an already-framed HTTP response.
 * The returned count is the decoded body size; the Response is not mutated.
 * Empty/identity bodies are copied as-is. Multiple stacked codings must be
 * decoded in reverse order by the caller using successive scratch slices.
 *
 * "br" needs working memory, which this function has not been given: it
 * answers ScratchTooSmall. Leave br out of Accept-Encoding, or call
 * decode_response_body_with.
 */
func decode_response_body[
    response: codec::Response,
    dst: mut slice[u8],
] return[i64!error::CompError] {
    mut none: array[u32, 1];
    return decode_response_body_with[response, dst, none[0 until 0]];
}

// The same, with work for "br": brotli::DECODE_WORK entries are enough for
// any body, brotli::MIN_WORK for most small ones. Other codings ignore it.
func decode_response_body_with[
    response: codec::Response,
    dst: mut slice[u8],
    work: mut slice[u32],
] return[i64!error::CompError] {
    expr coding            = trim_ows[response.headers.get["Content-Encoding"]];
    expr body              = response.body as slice[u8];
    mut coding_fields: i64 = 0;
    over[i = 0 until response.headers.len] {
        if[strings::equal_fold[response.headers.fields[i].name, "Content-Encoding"]] {
            set coding_fields += 1;
        };
    };
    if[coding_fields > 1] {
        return Err[error::CompError.UnsupportedVersion];
    };
    if[coding.len == 0 || strings::equal_fold[coding, "identity"]] {
        if[body.len > dst.len] {
            return Err[error::CompError.OutputTooSmall];
        };
        over[i = 0 until body.len] {
            set dst[i] = body[i];
        };
        return Ok[body.len as i64];
    };
    if[strings::find_byte[coding, 44] >= 0] {
        return Err[error::CompError.UnsupportedVersion];
    };
    if[strings::equal_fold[coding, "gzip"]] {
        return gzip::decompress[body, dst];
    };
    if[strings::equal_fold[coding, "deflate"]] {
        // RFC 9110 defines the HTTP deflate coding as a zlib data format.
        return zlib::decompress[body, dst];
    };
    if[strings::equal_fold[coding, "zstd"]] {
        return zstd::decompress[body, dst];
    };
    if[strings::equal_fold[coding, "br"]] {
        return brotli::decompress[body, dst, work];
    };
    return Err[error::CompError.UnsupportedVersion];
}
