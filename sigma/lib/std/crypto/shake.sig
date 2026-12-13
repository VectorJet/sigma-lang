/*
 * std/crypto/shake — the SHAKE128 / SHAKE256 extendable-output functions
 * (FIPS 202) on the Keccak sponge from std::crypto::sha3.
 *
 *   shake::shake256[seed, out[..]];          // any out.len
 *   mut x = shake::shake128_new[];
 *   x.update[a];  x.update[b];
 *   x.squeeze[out1[..]];  x.squeeze[out2[..]];   // a continuing stream
 */

mode[functional];

use[std::crypto::sha3];

func shake128_new[] return[sha3::Keccak] { return sha3::make[168, 31, 0]; }
func shake256_new[] return[sha3::Keccak] { return sha3::make[136, 31, 0]; }

func shake128[data: slice[u8], out: mut slice[u8]] {
    mut s = shake128_new[];
    s.update[data];
    s.squeeze[out];
}

func shake256[data: slice[u8], out: mut slice[u8]] {
    mut s = shake256_new[];
    s.update[data];
    s.squeeze[out];
}
