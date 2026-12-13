// std::crypto public-key algorithms through std::test: RFC 7748 X25519,
// RFC 8032 Ed25519, RFC 6979 P-256/P-384 ECDSA, RSA-SHA256 v1.5/PSS,
// X25519/P-256/P-384 ECDH, and DER / PEM / base64 key encodings.
// flags: --test
// args: -q
// expect-out: test result: ok. 9 passed; 0 failed; 0 filtered out
use[std::crypto::hex];
use[std::crypto::base64];
use[std::crypto::hash];
use[std::crypto::x25519];
use[std::crypto::ed25519];
use[std::crypto::ecdsa];
use[std::crypto::ecdh];
use[std::crypto::der];
use[std::crypto::pem];
use[std::crypto::secure];
use[std::crypto::rsa];
use[std::crypto::p384];

func hx[d: slice[u8], want: str] {
    mut s: array[u8, 400];
    match hex::encode[d, s[..]] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, want]; },
        Err[e] => { test::check[false, "hex encode"]; },
    };
}

func unhex[s: str, b: mut slice[u8]] return[u64] {
    return match hex::decode[s, b] {
        Ok[n] => n as u64,
        Err[e] => 0,
    };
}

func fail[what: str] {
    test::check[false, what];
}

func test_x25519[] {
    mut k: array[u8, 32];
    mut u: array[u8, 32];
    mut o: array[u8, 32];
    unhex["a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4", k[..]];
    unhex["e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c", u[..]];
    x25519::scalarmult[k[..], u[..], o[..]];
    hx[o[..], "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552"];
    // RFC 7748 6.1: Alice and Bob
    mut a: array[u8, 32];
    mut bp: array[u8, 32];
    unhex["77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a", a[..]];
    unhex["de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f", bp[..]];
    match x25519::shared[a[..], bp[..], o[..]] {
        Ok[n] => { hx[o[..], "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"]; },
        Err[e] => { fail["shared"]; },
    };
    mut zero: array[u8, 32];
    match x25519::shared[a[..], zero[..], o[..]] {
        Ok[n] => { fail["low-order point accepted"]; },
        Err[e] => {},
    };
}

func test_ed25519[] {
    mut sk: array[u8, 32];
    mut pk: array[u8, 32];
    mut sig: array[u8, 64];
    unhex["4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", sk[..]];
    match ed25519::public_key[sk[..], pk[..]] {
        Ok[n] => { hx[pk[..], "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"]; },
        Err[e] => { fail["public key"]; },
    };
    expr m = "\x72" as slice[u8];
    match ed25519::sign[sk[..], m, sig[..]] {
        Ok[n] => { hx[sig[..], "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"]; },
        Err[e] => { fail["sign"]; },
    };
    test::check[ed25519::verify[pk[..], m, sig[..]], "verify"];
    test::check[!ed25519::verify[pk[..], "\x73" as slice[u8], sig[..]], "other message"];
    // S + L is the same signature in a non-canonical form: rejected
    set sig[63] = sig[63] + 16;
    test::check[!ed25519::verify[pk[..], m, sig[..]], "non-canonical S"];
}

func test_ecdsa[] {
    mut sk: array[u8, 32];
    mut pk: array[u8, 65];
    mut sig: array[u8, 64];
    unhex["c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721", sk[..]];
    match ecdsa::public_key[sk[..], pk[..]] {
        Ok[n] => { hx[pk[1 until 33], "60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6"]; },
        Err[e] => { fail["public key"]; },
    };
    match ecdsa::sign[hash::Algorithm.Sha256, sk[..], "sample" as slice[u8], sig[..]] {
        Ok[n] => { hx[sig[..], "efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8"]; },
        Err[e] => { fail["sign"]; },
    };
    test::check[ecdsa::verify[hash::Algorithm.Sha256, pk[..], "sample" as slice[u8], sig[..]], "verify"];
    test::check[!ecdsa::verify[hash::Algorithm.Sha256, pk[..], "samplf" as slice[u8], sig[..]], "other message"];
    // compressed form of the same key
    mut cpk: array[u8, 33];
    set cpk[0] = 2 + (pk[64] & 1);
    over[i = 0 until 32] {
        set cpk[1 + i] = pk[1 + i];
    };
    test::check[ecdsa::verify[hash::Algorithm.Sha256, cpk[..], "sample" as slice[u8], sig[..]], "compressed key"];
}

func test_ecdh[] {
    expr curves: array[ecdh::Curve, 2] = [ecdh::Curve.X25519, ecdh::Curve.P256];
    over[c = 0 until 2] {
        expr cv = curves[c];
        expr pl = ecdh::public_len[cv] as u64;
        mut a: array[u8, 32];
        mut b: array[u8, 32];
        mut ap: array[u8, 65];
        mut bp: array[u8, 65];
        mut z1: array[u8, 32];
        mut z2: array[u8, 32];
        mut ok = true;
        match ecdh::keypair[cv, a[..], ap[..]] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        match ecdh::keypair[cv, b[..], bp[..]] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        match ecdh::shared[cv, a[..], bp[0 until pl], z1[..]] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        match ecdh::shared[cv, b[..], ap[0 until pl], z2[..]] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        test::check[ok && secure::equal[z1[..], z2[..]], "agreement"];
    };
}

func test_der_sig[] {
    mut rs: array[u8, 64];
    set rs[0] = 0x80;   // r needs a sign byte
    set rs[63] = 1;     // s is one byte
    mut d: array[u8, 80];
    match der::ecdsa_sig_encode[rs[..], d[..]] {
        Ok[n] => {
            hx[d[0 until 6], "302602210080"];
            mut back: array[u8, 64];
            match der::ecdsa_sig_decode[d[0 until (n as u64)], back[..]] {
                Ok[m] => { test::check[secure::equal[back[..], rs[..]], "round trip"]; },
                Err[e] => { fail["decode"]; },
            };
            set d[1] = d[1] + 1;
            match der::ecdsa_sig_decode[d[0 until (n as u64)], back[..]] {
                Ok[m] => { fail["bad length accepted"]; },
                Err[e] => {},
            };
        },
        Err[e] => { fail["encode"]; },
    };
}

// an OpenSSL-generated Ed25519 key (genpkey) in PKCS #8 PEM
expr ED_PEM: str = "-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VwBCIEIO+uePaxYJa/ZJMdJkNHqlTenn6fDyOSESguO1G5cByF\n-----END PRIVATE KEY-----\n";

func test_pem_base64[] {
    mut db: array[u8, 64];
    mut b = pem::block[];
    match pem::decode[ED_PEM, db[..], b] {
        Ok[n] => {
            test::eq[n, 48];
            test::eq_str[(ED_PEM as slice[u8])[(b.label_at as u64) until ((b.label_at + b.label_len) as u64)] as str, "PRIVATE KEY"];
            mut sk: array[u8, 32];
            match der::pkcs8_decode[db[0 until 48], sk[..]] {
                Ok[k] => {
                    test::check[k == der::KeyKind.Ed25519, "kind"];
                    hx[sk[0 until 4], "efae78f6"];
                    mut again: array[u8, 64];
                    match der::pkcs8_encode[der::KeyKind.Ed25519, sk[..], again[..]] {
                        Ok[m] => { test::check[secure::equal[again[0 until 48], db[0 until 48]], "pkcs8 round trip"]; },
                        Err[e] => { fail["pkcs8 encode"]; },
                    };
                    mut out: array[u8, 200];
                    match pem::encode["PRIVATE KEY", db[0 until 48], out[..]] {
                        Ok[m] => { test::eq_str[out[0 until (m as u64)] as str, ED_PEM]; },
                        Err[e] => { fail["pem encode"]; },
                    };
                },
                Err[e] => { fail["pkcs8"]; },
            };
        },
        Err[e] => { fail["pem decode"]; },
    };
    mut s: array[u8, 16];
    match base64::encode["\xfb\xff" as slice[u8], s[..], base64::Alphabet.UrlNoPad] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, "-_8"]; },
        Err[e] => { fail["b64url"]; },
    };
    match base64::encode["fo" as slice[u8], s[..], base64::Alphabet.Standard] {
        Ok[n] => { test::eq_str[s[0 until (n as u64)] as str, "Zm8="]; },
        Err[e] => { fail["b64"]; },
    };
    match base64::decode["Zm9=" as slice[u8], s[..], base64::Alphabet.Standard] {
        Ok[n] => { fail["non-canonical base64 accepted"]; },
        Err[e] => {},
    };
}


// OpenSSL-generated 2048-bit RSA key and SHA-256 signatures. The PSS vector
// uses MGF1-SHA-256 with a 32-byte salt.
expr RSA_SPKI_PEM: str = "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAuUZ1LL8Ym08iobL+/4UD\nM6loKPmEJtzFI5TnXlZzL8JzgnUPrcNfd2IRL0wDyzEgmIRy1lmFrhpHFVI1HThS\nMOqB/xa9zSK5bL8nU+G2SN3yXyRHmL8lutQ/dNV7n3JMLemReJDjWfKGP3Xl2nmz\nBEA0rVPNYEkZsq/uz/VgDj7F/1S4AGw7LsOj9CU0P340F/w1gmeCnj6Dh3TqlqbG\nbxvta+aOexPoapSS8QkqWQ902gZZRkMs7AU0oU2SjW7RkWEbJUTQ4MaowFuLnsmO\nKelaulstSOdyKWfLd94DEpYTNkC2F9fw/6LGhIoiCcq5j7rN97ciZ4BY8iLg2guZ\nHQIDAQAB\n-----END PUBLIC KEY-----\n";

expr RSA_PKCS1_PEM: str = "-----BEGIN RSA PUBLIC KEY-----\nMIIBCgKCAQEAuUZ1LL8Ym08iobL+/4UDM6loKPmEJtzFI5TnXlZzL8JzgnUPrcNf\nd2IRL0wDyzEgmIRy1lmFrhpHFVI1HThSMOqB/xa9zSK5bL8nU+G2SN3yXyRHmL8l\nutQ/dNV7n3JMLemReJDjWfKGP3Xl2nmzBEA0rVPNYEkZsq/uz/VgDj7F/1S4AGw7\nLsOj9CU0P340F/w1gmeCnj6Dh3TqlqbGbxvta+aOexPoapSS8QkqWQ902gZZRkMs\n7AU0oU2SjW7RkWEbJUTQ4MaowFuLnsmOKelaulstSOdyKWfLd94DEpYTNkC2F9fw\n/6LGhIoiCcq5j7rN97ciZ4BY8iLg2guZHQIDAQAB\n-----END RSA PUBLIC KEY-----\n";

expr RSA_V15_SIG: str = "b77c440f916c3e8c782bf1f1f5c95532baa1ca44db32505f70b1bba2f7e91341946a50a093d7f90efb1bb8353bf7d2141fd37ec93ced55e7c6193eacece2fee1e6b7d2faf3e128af0bcc84fc96b3bbabb9c4c4a45eecc6dcac35099a6f441f0e92ea94a1d438d38f6508111d5f1b4fe447c84efa7b00ced1b6578eecd89e31cfb57cc1a23b838148c6802c74d87b3761495d6c7b2e7f105a1bd03bbcd0d825e944aff2157808111b6479042ab6d0bc59b85e703ba020e58ed5ea6df0dd6f44fa1232d6904d51991a53c6e14e4c40f15a022474620332f2c8d4394a2464875f35dfa2cb99e5aefc10e01d9c7a8505a25a9fd2defc6a49ccaf45566edddf463127";

expr RSA_PSS_SIG: str = "1c1ec7a03ca6d0259b2d04c7496db72cb324dd319d330234686c790b29eba94eda30b566504c11f26e6f38f4f4e7dfe516f3eb51f278770ffc53beb9c2b751863df05577ab642cffbba85be1490142d7e0c640d9ce0108df536c08ea35b814103e18253b4399655094511ce4edc94a6167e857efbbfe2aa6820f92d127e2563e5d78ee253b384c55fd7a3902f0ff9eea6784d9ce5ba1f4ee9c32a936e17dad9078014e33806201bbda4da16ef6e6de2e3ad94e4b5f49ad1d29f0a75486db6a49608dc80479ef1bc109e1917d55c63b65ddfddb8062334f995ce8bb98f20ca3eaf4f01c09d692122c6358a6744349765cf7cd2c48d7765f3e50b971058e7729f5";

func test_rsa[] {
    mut scratch: array[u8, 512];
    mut key = rsa::public_key[];
    mut exponent: array[i64, 1];
    match rsa::public_key_from_pem[RSA_SPKI_PEM, scratch[..], key.modulus[..], exponent[..]] {
        Ok[n] => {
            set key.modulus_len = n;
            set key.exponent = exponent[0];
            test::eq[key.modulus_len, 256];
            test::eq[key.exponent, 65537];
            mut v15: array[u8, 256];
            expr vn = unhex[RSA_V15_SIG, v15[..]];
            test::eq[vn as i64, 256];
            test::check[rsa::verify_pkcs1_v15_sha256[key, "Sigma RSA verification vector" as slice[u8], v15[..]], "RSA PKCS1 v1.5 SHA-256"];
            test::check[!rsa::verify_pkcs1_v15_sha256[key, "wrong message" as slice[u8], v15[..]], "RSA v1.5 wrong message"];
            mut pss: array[u8, 256];
            expr pn = unhex[RSA_PSS_SIG, pss[..]];
            test::eq[pn as i64, 256];
            test::check[rsa::verify_pss_sha256[key, "Sigma RSA verification vector" as slice[u8], pss[..], 32], "RSA-PSS SHA-256"];
            test::check[!rsa::verify_pss_sha256[key, "Sigma RSA verification vector" as slice[u8], pss[..], 31], "RSA-PSS wrong salt length"];
            set pss[0] = pss[0] ^^ 1;
            test::check[!rsa::verify_pss_sha256[key, "Sigma RSA verification vector" as slice[u8], pss[..], 32], "RSA-PSS changed signature"];
        },
        Err[e] => { fail["RSA SPKI PEM import"]; },
    };
    // The DER entry point auto-detects SPKI versus raw PKCS #1.
    mut raw_der: array[u8, 512];
    mut raw_block = pem::block[];
    mut raw_key = rsa::public_key[];
    match pem::decode[RSA_SPKI_PEM, raw_der[..], raw_block] {
        Ok[dn] => {
            match rsa::public_key_from_der[raw_der[0 until (dn as u64)], raw_key.modulus[..], exponent[..]] {
                Ok[n] => {
                    set raw_key.modulus_len = n;
                    set raw_key.exponent = exponent[0];
                    test::check[secure::equal[key.modulus[0 until (n as u64)], raw_key.modulus[0 until (n as u64)]], "DER SPKI autodetect"];
                },
                Err[e] => { fail["RSA SPKI DER entry point"]; },
            };
        },
        Err[e] => { fail["RSA SPKI fixture decode"]; },
    };
    mut key2 = rsa::public_key[];
    match rsa::public_key_from_pem[RSA_PKCS1_PEM, scratch[..], key2.modulus[..], exponent[..]] {
        Ok[n] => { set key2.modulus_len = n; set key2.exponent = exponent[0]; test::eq[key2.exponent, 65537]; },
        Err[e] => { fail["RSA PKCS1 PEM import"]; },
    };
    test::check[secure::equal[key.modulus[0 until 256], key2.modulus[0 until 256]], "SPKI and PKCS1 modulus match"];
}


// OpenSSL-generated P-384 key and SHA-384 signature over the fixed message.
expr P384_POINT: str = "04608697c49e1a8ad7011562e93654b3e9627ae8ff68b9ae5cba9d78a52c0d9c67d3eec3a57acf789f35db20a3013b8a6e950d99b8a1b90a82b90f27e4cbb226e19a78b8a6537002f9664543083c03efced3a3bfc6db0fa7b284f1ff8cdeda8df7";
expr P384_SIG: str = "e565104ef8c06f7de6ceaff48110ba0ec6f4e0c495295e6fdd80723affbb75a9fabf2a2f5654f11a8a2e6738a055e7558b5401d33e2fb2541de7859dcf221edf0b5a698910ed49f1694a5e08bcfa6e9e73e5e1b88000dcd99b1f7edd7d1dfb79";
expr P384_SPKI_DER: str = "3076301006072a8648ce3d020106052b810400220362000480c2dbb89e6088c9eacb51f29c985a4e2b812164fa3beea68d7eaf09c0755ecdad7ae4cc4fdb0034ffd9e3262752df7653e49952617df7edf4dba990496f6e6104a073c5683d89f4e6c2e4489499cdce94caaf8d2a6f75f897e38ed3f52e1e05";
expr P384_PKCS8_DER: str = "3081b6020100301006072a8648ce3d020106052b8104002204819e30819b0201010430bc0e3e3fc96ab5f2692588d6f481a3cfe63ad0dd4ccc2c9df4718a5e8d96256169ab8ef80b17dedefa152cf2188a9afaa1640362000480c2dbb89e6088c9eacb51f29c985a4e2b812164fa3beea68d7eaf09c0755ecdad7ae4cc4fdb0034ffd9e3262752df7653e49952617df7edf4dba990496f6e6104a073c5683d89f4e6c2e4489499cdce94caaf8d2a6f75f897e38ed3f52e1e05";
expr P384_ECDH_SK: str = "bdccd70f915ed3865dc672146dc4c51ea9b97e38dda4fb6b1310d8af08bf35c5158fa7854c4362c4f308cd0ab367a2a4";
expr P384_ECDH_PEER: str = "0499c4b6bc4ba35dfb330748c6a7f017eb41981e7b73cede495258299d328582591d4d44e967fe5e9ba9028e4e7d58bf0c9c6d79247f31b887b9ad956f70cde9563eb1d177f4d73dbc01703016ec6957f923d1ed1110a3afe25251c43ddfb9902a";
expr P384_ECDH_SHARED: str = "1150535d62a04428ea1418a78c4f1f2f24e099860666777e1ce07645a71b0aef1a0a3579ed60e1d63b46769271976ce4";

func test_p384[] {
    mut pk: array[u8, 97];
    mut sig: array[u8, 96];
    unhex[P384_POINT, pk[..]];
    unhex[P384_SIG, sig[..]];
    expr msg = "Sigma P-384 verification vector" as slice[u8];
    test::check[p384::verify[hash::Algorithm.Sha384, pk[..], msg, sig[..]], "P-384 OpenSSL SHA-384 signature"];
    test::check[!p384::verify[hash::Algorithm.Sha384, pk[..], "wrong message" as slice[u8], sig[..]], "P-384 wrong message"];
    // compressed SEC1 form of the same public key
    mut compressed: array[u8, 49];
    set compressed[0] = 2 + (pk[96] & 1);
    over[i = 0 until 48] { set compressed[1 + i] = pk[1 + i]; };
    test::check[p384::verify[hash::Algorithm.Sha384, compressed[..], msg, sig[..]], "P-384 compressed key"];
    set sig[95] = sig[95] ^^ 1;
    test::check[!p384::verify[hash::Algorithm.Sha384, pk[..], msg, sig[..]], "P-384 changed signature"];
    // X.509 signatures encode r || s as a DER SEQUENCE of two INTEGERs.
    mut der_sig: array[u8, 112];
    match der::ecdsa_p384_sig_encode[sig[..], der_sig[..]] {
        Ok[n] => {
            mut decoded: array[u8, 96];
            match der::ecdsa_p384_sig_decode[der_sig[0 until (n as u64)], decoded[..]] {
                Ok[m] => { test::check[secure::equal[decoded[..], sig[..]], "P-384 DER signature roundtrip"]; },
                Err[e] => { fail["P-384 DER signature decode"]; },
            };
        },
        Err[e] => { fail["P-384 DER signature encode"]; },
    };
    // P-384 SubjectPublicKeyInfo and PKCS #8 use the secp384r1 curve OID.
    mut spki: array[u8, 128];
    match der::spki_encode[der::KeyKind.P384, pk[..], spki[..]] {
        Ok[n] => {
            mut decoded_pk: array[u8, 97];
            match der::spki_decode[spki[0 until (n as u64)], decoded_pk[..]] {
                Ok[k] => { test::check[k == der::KeyKind.P384 && secure::equal[pk[..], decoded_pk[..]], "P-384 SPKI roundtrip"]; },
                Err[e] => { fail["P-384 SPKI decode"]; },
            };
        },
        Err[e] => { fail["P-384 SPKI encode"]; },
    };
    // Decode independently generated OpenSSL SubjectPublicKeyInfo.
    mut external_spki: array[u8, 128];
    mut external_spki_pk: array[u8, 97];
    expr spki_len = unhex[P384_SPKI_DER, external_spki[..]];
    match der::spki_decode[external_spki[0 until spki_len], external_spki_pk[..]] {
        Ok[k] => {
            test::check[k == der::KeyKind.P384, "OpenSSL P-384 SPKI kind"];
            mut expected_point: array[u8, 97];
            unhex["0480c2dbb89e6088c9eacb51f29c985a4e2b812164fa3beea68d7eaf09c0755ecdad7ae4cc4fdb0034ffd9e3262752df7653e49952617df7edf4dba990496f6e6104a073c5683d89f4e6c2e4489499cdce94caaf8d2a6f75f897e38ed3f52e1e05", expected_point[..]];
            test::check[secure::equal[external_spki_pk[..], expected_point[..]], "OpenSSL P-384 SPKI point"];
        },
        Err[e] => { fail["OpenSSL P-384 SPKI decode"]; },
    };
    // Decode an OpenSSL PKCS #8 PrivateKeyInfo with embedded ECPrivateKey.
    mut external_pkcs8: array[u8, 256];
    mut external_sk: array[u8, 48];
    expr pkcs8_len = unhex[P384_PKCS8_DER, external_pkcs8[..]];
    match der::pkcs8_decode[external_pkcs8[0 until pkcs8_len], external_sk[..]] {
        Ok[k] => {
            test::check[k == der::KeyKind.P384, "OpenSSL P-384 PKCS8 kind"];
            mut expected_sk: array[u8, 48];
            unhex["bc0e3e3fc96ab5f2692588d6f481a3cfe63ad0dd4ccc2c9df4718a5e8d96256169ab8ef80b17dedefa152cf2188a9afa", expected_sk[..]];
            test::check[secure::equal[external_sk[..], expected_sk[..]], "OpenSSL P-384 PKCS8 scalar"];
        },
        Err[e] => { fail["OpenSSL P-384 PKCS8 decode"]; },
    };
    mut p384_sk: array[u8, 48];
    set p384_sk[47] = 1;
    mut pkcs8: array[u8, 96];
    match der::pkcs8_encode[der::KeyKind.P384, p384_sk[..], pkcs8[..]] {
        Ok[n] => {
            mut decoded_sk: array[u8, 48];
            match der::pkcs8_decode[pkcs8[0 until (n as u64)], decoded_sk[..]] {
                Ok[k] => { test::check[k == der::KeyKind.P384 && secure::equal[p384_sk[..], decoded_sk[..]], "P-384 PKCS8 roundtrip"]; },
                Err[e] => { fail["P-384 PKCS8 decode"]; },
            };
        },
        Err[e] => { fail["P-384 PKCS8 encode"]; },
    };
    // d=1 must produce the published curve generator.
    mut one_sk: array[u8, 48];
    set one_sk[47] = 1;
    mut generator: array[u8, 97];
    match p384::public_key[one_sk[..], generator[..]] {
        Ok[n] => {
            test::eq[n, 97];
            hx[generator[..], "04aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab73617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f"];
        },
        Err[e] => { fail["P-384 generator public key"]; },
    };
    mut own_sig: array[u8, 96];
    match p384::sign[hash::Algorithm.Sha384, one_sk[..], msg, own_sig[..]] {
        Ok[n] => { test::eq[n, 96]; test::check[p384::verify[hash::Algorithm.Sha384, generator[..], msg, own_sig[..]], "P-384 sign/verify"] ; },
        Err[e] => { fail["P-384 deterministic sign"]; },
    };
}

func test_ecdh_p384[] {
    mut alice_sk: array[u8, 48];
    mut bob_sk: array[u8, 48];
    mut alice_pk: array[u8, 97];
    mut bob_pk: array[u8, 97];
    mut alice_z: array[u8, 48];
    mut bob_z: array[u8, 48];
    mut ok = true;
    match ecdh::keypair[ecdh::Curve.P384, alice_sk[..], alice_pk[..]] { Ok[n] => { test::eq[n, 97]; }, Err[e] => { set ok = false; } };
    match ecdh::keypair[ecdh::Curve.P384, bob_sk[..], bob_pk[..]] { Ok[n] => { test::eq[n, 97]; }, Err[e] => { set ok = false; } };
    match ecdh::shared[ecdh::Curve.P384, alice_sk[..], bob_pk[..], alice_z[..]] { Ok[n] => { test::eq[n, 48]; }, Err[e] => { set ok = false; } };
    match ecdh::shared[ecdh::Curve.P384, bob_sk[..], alice_pk[..], bob_z[..]] { Ok[n] => { test::eq[n, 48]; }, Err[e] => { set ok = false; } };
    test::check[ok && secure::equal[alice_z[..], bob_z[..]], "P-384 ECDH agreement"];
    // Independent OpenSSL ECDH vector, not just Sigma-to-Sigma agreement.
    mut vector_sk: array[u8, 48];
    mut vector_peer: array[u8, 97];
    mut vector_shared: array[u8, 48];
    unhex[P384_ECDH_SK, vector_sk[..]];
    unhex[P384_ECDH_PEER, vector_peer[..]];
    match ecdh::shared[ecdh::Curve.P384, vector_sk[..], vector_peer[..], vector_shared[..]] {
        Ok[n] => {
            test::eq[n, 48];
            hx[vector_shared[..], P384_ECDH_SHARED];
        },
        Err[e] => { fail["P-384 OpenSSL ECDH vector"]; },
    };
    mut bad: array[u8, 97];
    mut bad_point: array[p384::Point, 1];
    test::check[!p384::decode_point[bad[..], bad_point[..]], "P-384 rejects invalid point"];
}
