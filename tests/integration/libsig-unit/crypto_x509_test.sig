// OpenSSL 3.5.7 X.509 chain: P-256 TLS leaf -> P-384 intermediate -> RSA root.
// The leaf contains DNS/IP SANs and serverAuth EKU.
// flags: --test
// args: -q
// expect-out: test result: ok. 2 passed; 0 failed; 0 filtered out
use[std::crypto::x509];
use[std::crypto::pem];

expr CHAIN_PEM: str = "-----BEGIN CERTIFICATE-----\nMIICDjCCAZSgAwIBAgIUafc3lXoNQMxWx20cR7HmVIULUlowCgYIKoZIzj0EAwMw\nIjEgMB4GA1UEAwwXU2lnbWEgVGVzdCBJbnRlcm1lZGlhdGUwHhcNMjYxMTI1MTMy\nODM5WhcNMjcxMTI1MTMyODM5WjAfMR0wGwYDVQQDDBRpZ25vcmVkLmV4YW1wbGUu\ndGVzdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABFaz/M6gX5TNsVS6iSfUSvWr\n1aSnfqLQy6rKU4rYZ5KZagcIkD4hkXeesonZZfxSNTwMB/TcxjxBPm0P05A4Msmj\ngaowgacwDAYDVR0TAQH/BAIwADAOBgNVHQ8BAf8EBAMCB4AwEwYDVR0lBAwwCgYI\nKwYBBQUHAwEwMgYDVR0RBCswKYIMZXhhbXBsZS50ZXN0ghMqLndpbGQuZXhhbXBs\nZS50ZXN0hwR/AAABMB0GA1UdDgQWBBRxNcbxHlwnZf93CY8Q0GAL5mStnDAfBgNV\nHSMEGDAWgBSztslT4Hp4o3y4uOwnN85lpzBo2zAKBggqhkjOPQQDAwNoADBlAjBA\n72BeyGamr5eMtgOoZ4AWojvVRnrWy6HPSyhwro7qP8MmMJK2KwLVp4g+yFLqRe4C\nMQCT7H8LyHyBzal6cHTmzV6JgIsJRRuFnkQiFr3nJl2bclaSDgolGOvWBFRJXLYz\nmOc=\n-----END CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\nMIICgjCCAWqgAwIBAgIUW9aDcY9MAcTzWFL+WTLM/T1qg5gwDQYJKoZIhvcNAQEL\nBQAwGjEYMBYGA1UEAwwPU2lnbWEgVGVzdCBSb290MB4XDTI2MTEyNTEzMjgzOFoX\nDTMyMDUxNzEzMjgzOFowIjEgMB4GA1UEAwwXU2lnbWEgVGVzdCBJbnRlcm1lZGlh\ndGUwdjAQBgcqhkjOPQIBBgUrgQQAIgNiAASEjph070Mwd8E0te5CTADOSPMZZ1Vg\nS2zx+bADySMcgvo2AVjpsfuSJJBk7oq9atU+YVKNrJwUjZTgH9Ynvs44r31Qcwnc\n3Ndp9G4+L6VQK4MIQRxtJMcF9h+x1Nzb8lyjZjBkMBIGA1UdEwEB/wQIMAYBAf8C\nAQAwDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBSztslT4Hp4o3y4uOwnN85lpzBo\n2zAfBgNVHSMEGDAWgBTmlOvJDgcen0U5pualAMuH13vyTTANBgkqhkiG9w0BAQsF\nAAOCAQEA45xczp1Y3evlYXLgRqIz37HkxFCosk3m6azkDdqB6l/7DrDt70x7Z6Tp\naAvUKgKB41C9hclLPhaRg5KKUUuJlBYCxDlkCNs2cNUueKAX58w9xcUUJMZj7Jjj\n/UZdmRZ3A9QgQ4kI9G53KuZZc/sGGI7q4kTVZa5FEUMrdbSbLdk7WmS+9EK/GQNH\nx9/Cr1QW6Cv7TWz4d8EdRiogvF88ckvsTfTvWSiOgMsTGoH+IkL9uficGvSL7BCr\nzALp0s7G1lPkqdFJU5VqlMcSiaLh5HK/hrP/NYLje5ofWT+YR67lxmoGSvXGn0rS\nIxJAJtQlIUaebB43/Ni5iKb+vIE0mQ==\n-----END CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\nMIIDKDCCAhCgAwIBAgIUDEUne9kjua9s/Paf76UAQ9CUMDswDQYJKoZIhvcNAQEL\nBQAwGjEYMBYGA1UEAwwPU2lnbWEgVGVzdCBSb290MB4XDTI2MTEyNTEzMjgzOFoX\nDTM2MTEyMjEzMjgzOFowGjEYMBYGA1UEAwwPU2lnbWEgVGVzdCBSb290MIIBIjAN\nBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA8yFVWjoi4yExXD78T3fURwJqz7b7\n/XYTlpOWX7x/Ej5mJbE+WxOAxNQK9UNdiZ8ToH4LHC93ogW5pu6cZl+DKsCKz+dG\n6sYWqdEmAZ1ET8+xunxT5Yvd8oEofO9e+5Zp5BOll5qbDN7kt55qfg+rWkutURXN\nd84wFyiHVY5RL8UHJ3yjKIpjCegqMH4qz5bwDs+jHd1CvNvVFVPoIQSiM+xiolk7\ncRwrV6vgbnX4awoGd1nw714YPSKQYT54EVMo7ATgeUel8R+ftnuEfzb6AYP8MIZl\nKUGKazADeVY6arzYLFuadNsKGvuH79wZcixorXcdVKXlerWqOu9snrohMQIDAQAB\no2YwZDAfBgNVHSMEGDAWgBTmlOvJDgcen0U5pualAMuH13vyTTASBgNVHRMBAf8E\nCDAGAQH/AgEBMA4GA1UdDwEB/wQEAwIBBjAdBgNVHQ4EFgQU5pTryQ4HHp9FOabm\npQDLh9d78k0wDQYJKoZIhvcNAQELBQADggEBAGXLNX/sDmyeCbDvjlgPsucW+Kg4\nAiVxo0Wcef32WXsv/kqhgiMxWhnzXWjY2EezyXmpspDwj7ir9mHc9MJQVo+Uz/a1\nWxHLD2CeIOF06TWd0yxcYnQayCs/cETx2kWkR14Yp//goOXDv5AqdueG80IanOb8\nq/MMWLO9/cPKhhy2k0laSBWiHtUBjMNlHivdfiuJzwsc5RfdIQd+p5k0eOwydsOS\n9sqBVCO0k+4dHL/l1GPCUDWftDn2wBhh5rfohCBYM+Riv7NBrL/7xioTckkX+BJ3\nAnVE5eESPpIJtLOk6e388aBEbNpYJTaSp9g/AzKjNUxNf460ceJrcS1WLWI=\n-----END CERTIFICATE-----\n";

func test_x509_chain[] {
    mut der_bytes: array[u8, 8192];
    mut certs: array[x509::Certificate, 8];
    match x509::parse_pem_bundle[CHAIN_PEM, der_bytes[..], certs[..]] {
        Ok[count] => {
            test::eq[count, 3];
            // PEM order is leaf, intermediate, root. Trust is never implicit.
            set certs[2].trusted = true;
            test::check[certs[0].signature_algorithm == x509::SignatureAlgorithm.EcdsaSha384, "leaf ECDSA-SHA384 algorithm"];
            test::check[certs[1].signature_algorithm == x509::SignatureAlgorithm.RsaSha256, "intermediate RSA-SHA256 algorithm"];
            test::check[x509::verify_signature[der_bytes[..], certs[0], certs[1]], "P-384 issuer verifies leaf"];
            test::check[x509::verify_signature[der_bytes[..], certs[1], certs[2]], "RSA root verifies intermediate"];
            test::check[x509::valid_at[der_bytes[..], certs[0], "20261125150000Z"], "valid UTC instant"];
            test::check[!x509::valid_at[der_bytes[..], certs[0], "20261124150000Z"], "before notBefore"];
            test::check[!x509::valid_at[der_bytes[..], certs[0], "20271126150000Z"], "after notAfter"];
            test::check[x509::matches_dns[der_bytes[..], certs[0], "example.test"], "exact DNS SAN"];
            test::check[x509::matches_dns[der_bytes[..], certs[0], "api.wild.example.test"], "wildcard DNS SAN"];
            test::check[!x509::matches_dns[der_bytes[..], certs[0], "a.b.wild.example.test"], "wildcard only one label"];
            test::check[!x509::matches_dns[der_bytes[..], certs[0], "ignored.example.test"], "no CN fallback"];
            mut ip: array[u8, 4] = [127, 0, 0, 1];
            test::check[x509::matches_ip[der_bytes[..], certs[0], ip[..]], "IP address SAN"];
            test::check[x509::validate_chain_ip[der_bytes[..], certs[..], count, ip[..], "20261125150000Z"], "IP chain validation"];
            set ip[3] = 2;
            test::check[!x509::validate_chain_ip[der_bytes[..], certs[..], count, ip[..], "20261125150000Z"], "wrong IP chain validation"];
            test::check[!x509::matches_ip[der_bytes[..], certs[0], ip[..]], "wrong IP SAN"];
            test::check[x509::validate_chain[der_bytes[..], certs[..], count, "example.test", "20261125150000Z"], "build chain to explicit root"];
            test::check[!x509::validate_chain[der_bytes[..], certs[..], count, "wrong.example", "20261125150000Z"], "reject wrong hostname"];
            set certs[2].path_len = 0;
            test::check[!x509::validate_chain[der_bytes[..], certs[..], count, "example.test", "20261125150000Z"], "enforce root pathLenConstraint"];
            set certs[2].path_len = 1;
            set certs[2].trusted = false;
            test::check[!x509::validate_chain[der_bytes[..], certs[..], count, "example.test", "20261125150000Z"], "reject untrusted root"];
            set certs[2].trusted = true;
            set der_bytes[certs[0].signature_at] = der_bytes[certs[0].signature_at] ^^ 1;
            test::check[!x509::verify_signature[der_bytes[..], certs[0], certs[1]], "reject changed certificate signature"];
            test::check[!x509::validate_chain[der_bytes[..], certs[..], count, "example.test", "20261125150000Z"], "reject tampered chain"];
        },
        Err[e] => { test::check[false, "parse OpenSSL X.509 chain"]; },
    };
}

func test_x509_parse_individual[] {
    mut der_bytes: array[u8, 8192];
    mut block = pem::block[];
    match pem::decode_from[CHAIN_PEM, 0, der_bytes[..], block] {
        Ok[n0] => {
            expr raw_pem = CHAIN_PEM as slice[u8];
            mut bad_pem: array[u8, 8192];
            over[i = 0 until raw_pem.len] { set bad_pem[i] = raw_pem[i]; };
            set bad_pem[raw_pem.len] = 106;
            set bad_pem[raw_pem.len + 1] = 117;
            set bad_pem[raw_pem.len + 2] = 110;
            set bad_pem[raw_pem.len + 3] = 107;
            expr bad_pem_text = bad_pem[0 until (raw_pem.len + 4)] as str;
            mut bad_der: array[u8, 8192];
            mut bad_certs: array[x509::Certificate, 8];
            match x509::parse_pem_bundle[bad_pem_text, bad_der[..], bad_certs[..]] {
                Ok[n] => { test::check[false, "reject trailing PEM junk"]; },
                Err[e] => {},
            };
            mut trailing = x509::certificate[];
            match x509::parse[der_bytes[0 until ((n0 + 1) as u64)], trailing] {
                Ok[n] => { test::check[false, "reject trailing DER bytes"]; },
                Err[e] => {},
            };
            mut cert0 = x509::certificate[];
            match x509::parse_at[der_bytes[..], 0, cert0] {
                Ok[n] => { test::eq[n, n0]; },
                Err[e] => { test::check[false, "parse leaf DER"]; },
            };
            mut block1 = pem::block[];
            match pem::decode_from[CHAIN_PEM, block.next, der_bytes[n0 until der_bytes.len], block1] {
                Ok[n1] => {
                    mut cert1 = x509::certificate[];
                    match x509::parse_at[der_bytes[..], n0, cert1] {
                        Ok[n] => { test::eq[n, n1]; },
                        Err[e] => { test::check[false, "parse intermediate DER"]; },
                    };
                    mut block2 = pem::block[];
                    match pem::decode_from[CHAIN_PEM, block1.next, der_bytes[(n0 + n1) until der_bytes.len], block2] {
                        Ok[n2] => {
                            mut cert2 = x509::certificate[];
                            match x509::parse_at[der_bytes[..], n0 + n1, cert2] {
                                Ok[n] => { test::eq[n, n2]; },
                                Err[e] => { test::check[false, "parse root DER"]; },
                            };
                        },
                        Err[e] => { test::check[false, "decode root PEM"]; },
                    };
                },
                Err[e] => { test::check[false, "decode intermediate PEM"]; },
            };
        },
        Err[e] => { test::check[false, "decode leaf PEM"]; },
    };
}
