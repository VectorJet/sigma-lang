# Cryptography

`std::crypto` provides hash functions, message authentication, encryption, signatures, and
key derivation.

| Purpose | Module |
|---|---|
| storage of passwords | `std::crypto::password` |
| generation of keys, tokens, and salts | `std::crypto::random` |
| integrity of data | `std::crypto::sha2` |
| authentication with a shared key | `std::crypto::hmac` |
| encryption | `std::crypto::aead` |
| signatures | `std::crypto::ed25519` |

The functions take slices of bytes and write to a buffer provided by the caller.
`"text" as slice[u8]` views a text as bytes.

## Hash functions

```sigma run title="SHA-256 in hexadecimal"
use[std::io];
use[std::crypto::sha2];
use[std::crypto::hex];

func main[] return[i64!_] {
    mut digest: array[u8, 32];
    sha2::sha256["abc" as slice[u8], digest[..]];
    mut text: array[u8, 64];
    expr n = hex::encode[digest[..], text[..]]?;
    io::print[text[0 until n] as str, "\n"];
    return Ok[0];
}
```

```text expect=0
ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
```

Data that is received in parts is hashed incrementally: `sha2::sha256_new[]` creates a
hasher, `h.update[part]` adds data, and `h.final[digest[..]]` writes the digest.

`std::crypto::hash` selects the algorithm at run time (`hash::Algorithm.Sha256`, `Sha512`,
`Blake2b512`, and others). `std::crypto::blake3` and `std::crypto::sha3` are separate modules.
MD5 and SHA-1 are provided for compatibility and are not secure.

## Random bytes

`random::fill[buf]?` obtains bytes from the secure generator of the operating system.
`random::below[n]?` yields a uniformly distributed integer less than `n`.

## Passwords

`password::hash` generates a salt and writes a text that contains the algorithm, its
parameters, the salt, and the hash:

```sigma run title="Storage and verification of a password"
use[std::io];
use[std::alloc::heap];
use[std::crypto::password];

func main[] return[i64!_] {
    expr a = heap::default_allocator[];
    mut buf: array[u8, password::MAX_LEN];
    expr n = password::hash["hunter2" as slice[u8], password::defaults[], buf[..], a]?;
    expr stored = buf[0 until n] as str;

    io::print[stored[0 until 10], "\n"];
    io::print[password::verify["hunter2" as slice[u8], stored, a]?, " "];
    io::print[password::verify["guess" as slice[u8], stored, a]?, "\n"];
    return Ok[0];
}
```

```text expect=0
$argon2id$
true false
```

The default algorithm is Argon2id with 19 MiB of memory.

## Message authentication

```sigma run title="HMAC"
use[std::io];
use[std::crypto::hash];
use[std::crypto::hmac];

func main[] {
    expr alg = hash::Algorithm.Sha256;
    expr key = "secret key" as slice[u8];
    mut tag: array[u8, 32];
    hmac::hmac[alg, key, "pay 10" as slice[u8], tag[..]];
    io::print[hmac::verify[alg, key, "pay 10" as slice[u8], tag[..]], " "];
    io::print[hmac::verify[alg, key, "pay 99" as slice[u8], tag[..]], "\n"];
}
```

```text expect=0
true false
```

A tag must be compared with `verify`, whose execution time does not depend on the contents.
`secure::equal` provides the same property for other values.

## Encryption

`aead::seal` encrypts a message and appends an authentication tag of 16 bytes. `aead::open`
verifies the tag and decrypts, or returns an error:

```sigma run title="Authenticated encryption"
use[std::io];
use[std::crypto::aead];
use[std::crypto::random];

func main[] return[i64!_] {
    mut key: array[u8, 32];
    mut nonce: array[u8, 12];
    random::fill[key[..]]?;
    random::fill[nonce[..]]?;
    expr aad = "header" as slice[u8];

    mut sealed: array[u8, 64];
    expr n = aead::seal[key[..], nonce[..], aad, "attack at dawn" as slice[u8], sealed[..]]?;
    mut plain: array[u8, 64];
    expr m = aead::open[key[..], nonce[..], aad, sealed[0 until n], plain[..]]?;
    io::print[n, " ", plain[0 until m] as str, "\n"];

    set sealed[0] = sealed[0] ^^ 1;
    match aead::open[key[..], nonce[..], aad, sealed[0 until n], plain[..]] {
        Ok[_] => io::print["accepted\n"],
        Err[_] => io::print["rejected\n"],
    };
    return Ok[0];
}
```

```text expect=0
30 attack at dawn
rejected
```

A nonce must not be used twice with the same key. Randomly generated nonces for a large
number of messages require `aead::xseal` and `aead::xopen`, whose nonce has 24 bytes. The
argument `aad` is authenticated and not encrypted; it may be empty.

`seal` uses ChaCha20-Poly1305. `gcm_seal` and `gcm_open` use AES-GCM.

## Further modules

| Module | Contents |
|---|---|
| `std::crypto::ed25519` | `keypair`, `sign`, `verify` |
| `std::crypto::x25519`, `ecdh` | key agreement |
| `std::crypto::ecdsa`, `rsa`, `p384` | further signature algorithms |
| `std::crypto::hkdf`, `pbkdf2`, `scrypt`, `argon2` | key derivation |
| `std::crypto::x509`, `pem`, `der` | certificates |
| `std::crypto::secure` | `wipe` erases memory; `lock` prevents it from being swapped |

Encrypted connections use TLS, described in [Networking](net.md).
