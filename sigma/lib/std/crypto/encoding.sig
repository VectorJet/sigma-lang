/*
 * std/crypto/encoding — the text encodings crypto data travels in, in one
 * place: hex and base64 (std::crypto::hex, std::crypto::base64), PEM
 * armour (std::crypto::pem) and DER (std::crypto::der).
 *
 *   use[std::crypto::encoding];
 *   encoding::hex_encode[digest, s[..]]?;
 *   encoding::b64_encode[data, s[..], base64::Alphabet.UrlNoPad]?;
 */

mode[functional];

use[std::core::errors];
use[std::crypto::hex];
use[std::crypto::base64];

func hex_encode[src: slice[u8], dst: mut slice[u8]] return[i64!errors::CoreError] {
    return hex::encode[src, dst];
}

func hex_decode[src: str, dst: mut slice[u8]] return[i64!errors::CoreError] {
    return hex::decode[src, dst];
}

func b64_encode[src: slice[u8], dst: mut slice[u8], a: base64::Alphabet] return[i64!errors::CoreError] {
    return base64::encode[src, dst, a];
}

func b64_decode[src: slice[u8], dst: mut slice[u8], a: base64::Alphabet] return[i64!errors::CoreError] {
    return base64::decode[src, dst, a];
}
