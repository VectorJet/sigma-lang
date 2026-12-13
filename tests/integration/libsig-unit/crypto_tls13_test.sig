// TLS 1.3 (RFC 8446): HKDF-Expand-Label/key schedule/Finished, AES-GCM
// records, ClientHello (including IDNA SNI), ServerHello and X25519 share.
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::crypto::tls13];
use[std::crypto::hex];
use[std::crypto::hash];
use[std::crypto::x25519];
use[std::crypto::ct];
use[std::crypto::secure];
use[std::crypto::error];
use[std::crypto::bits];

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

func fail[what: str] { test::check[false, what]; }

func test_tls13_key_schedule[] {
    mut secret: array[u8, 32];
    over[i = 0 until 32] { set secret[i] = i as u8; };
    mut key: array[u8, 16];
    match tls13::hkdf_expand_label[secret[..], "key", "" as slice[u8], key[..]] {
        Ok[n] => { hx[key[..], "9c9783cf77ea32d44f369da41f19f3cc"]; },
        Err[e] => { fail["HKDF-Expand-Label key"]; },
    };
    mut finished: array[u8, 32];
    match tls13::hkdf_expand_label[secret[..], "finished", "" as slice[u8], finished[..]] {
        Ok[n] => { hx[finished[..], "38bfb0a834fc61265acc278446da8b66db085dbf77c75210a53deb87a4cc7d0e"]; },
        Err[e] => { fail["HKDF-Expand-Label finished"]; },
    };

    mut shared: array[u8, 32];
    over[i = 0 until 32] { set shared[i] = (32 + i) as u8; };
    expr transcript = "clienthello||serverhello" as slice[u8];
    mut schedule = tls13::key_schedule[];
    match tls13::handshake_key_schedule[shared[..], transcript, schedule] {
        Ok[n] => {
            hx[schedule.early_secret[..], "33ad0a1c607ec03b09e6cd9893680ce210adf300aa1f2660e1b22e10f170f92a"];
            hx[schedule.handshake_secret[..], "a07aa32e1f50d12a76d9fe57d188e01e88f1076aa240f59107dd9a6054aac7aa"];
            hx[schedule.client_handshake[..], "86b2078f97d1efd1c18c11cdff0538c577789e8bafcd2f7a5aae53147b3ce499"];
            hx[schedule.server_handshake[..], "3afa09520d809f1fe614dc5134f0792d23bd00a89811d2a1d0eb2e5852ef7634"];
            hx[schedule.master_secret[..], "fac3a76d2459761dd95711164dbdf69610f2d914055aeb86bc502bb635b6d676"];
        },
        Err[e] => { fail["handshake key schedule"]; },
    };
    mut transcript_hash: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, transcript, transcript_hash[..]];
    mut verify: array[u8, 32];
    match tls13::finished_verify_data[schedule.server_handshake[..], transcript_hash[..], verify[..]] {
        Ok[n] => {
            hx[verify[..], "1f3c4bfc8d097dea0df5c091f8344ade8b5bf91bbbb4ea013d871290eb5bff33"];
            test::check[tls13::verify_finished[schedule.server_handshake[..], transcript_hash[..], verify[..]], "Finished verifies"];
            set verify[0] = verify[0] ^^ 1;
            test::check[!tls13::verify_finished[schedule.server_handshake[..], transcript_hash[..], verify[..]], "Finished rejects tamper"];
        },
        Err[e] => { fail["Finished generation"]; },
    };
    mut server_finished: array[u8, 36];
    set server_finished[0] = 20;
    set server_finished[3] = 32;
    mut valid: array[u8, 32];
    match tls13::finished_verify_data[schedule.server_handshake[..], transcript_hash[..], valid[..]] {
        Ok[n] => { over[i = 0 until 32] { set server_finished[4 + i] = valid[i]; }; },
        Err[e] => { fail["Finished message setup"]; },
    };
    test::check[tls13::verify_finished_message[server_finished[..], schedule.server_handshake[..], transcript], "Finished handshake message"];
    set server_finished[4] = server_finished[4] ^^ 1;
    test::check[!tls13::verify_finished_message[server_finished[..], schedule.server_handshake[..], transcript], "bad Finished handshake message"];

    // Derive application traffic secrets after appending authenticated server Finished.
    mut valid_finished: array[u8, 32];
    match tls13::finished_verify_data[schedule.server_handshake[..], transcript_hash[..], valid_finished[..]] {
        Ok[n] => {}, Err[e] => { fail["Finished regenerate"]; },
    };
    mut transcript_after: array[u8, 64];
    over[i = 0 until transcript.len] { set transcript_after[i] = transcript[i]; };
    set transcript_after[transcript.len] = 20;
    set transcript_after[transcript.len + 1] = 0;
    set transcript_after[transcript.len + 2] = 0;
    set transcript_after[transcript.len + 3] = 32;
    over[i = 0 until 32] { set transcript_after[(transcript.len as u64) + 4 + (i as u64)] = valid_finished[i]; };
    match tls13::application_key_schedule[schedule, transcript_after[0 until (transcript.len + 36)]] {
        Ok[n] => {
            hx[schedule.client_application[..], "6a80fb16f31400fa5d90ac832ebdd3c624a4b7b747c23096007c4b451ab2f536"];
            hx[schedule.server_application[..], "eac39a796ca079efade62efac95645d9da549bd902e86eb7a8fe5f7ed649986c"];
        },
        Err[e] => { fail["application key schedule"]; },
    };
}

func test_tls13_records[] {
    mut secret: array[u8, 32];
    over[i = 0 until 32] { set secret[i] = i as u8; };
    mut sender = tls13::traffic_key[];
    mut receiver = tls13::traffic_key[];
    match tls13::derive_traffic_key[secret[..], sender] { Ok[n] => {}, Err[e] => { fail["sender traffic key"]; } };
    match tls13::derive_traffic_key[secret[..], receiver] { Ok[n] => {}, Err[e] => { fail["receiver traffic key"]; } };
    hx[sender.key[..], "9c9783cf77ea32d44f369da41f19f3cc"];
    hx[sender.iv[..], "2f41c846a431a163814bcd71"];
    mut record: array[u8, 128];
    expr plain = "TLS 1.3 application payload" as slice[u8];
    match tls13::record_seal[sender, 23, plain, record[..]] {
        Ok[n] => {
            test::eq[n as i64, 5 + (plain.len as i64) + 1 + 16];
            test::eq[sender.sequence as i64, 1];
            test::check[record[0] == 23 && record[1] == 3 && record[2] == 3, "TLSCiphertext header"];
            mut opened: array[u8, 128];
            mut kind: array[u8, 1];
            match tls13::record_open[receiver, record[0 until (n as u64)], opened[..], kind[..]] {
                Ok[m] => {
                    test::eq[m, plain.len as i64];
                    test::check[kind[0] == 23 && secure::equal[opened[0 until (m as u64)], plain], "record round trip"];
                    test::eq[receiver.sequence as i64, 1];
                },
                Err[e] => { fail["record open"]; },
            };
            mut bad: array[u8, 128];
            over[i = 0 until (n as u64)] { set bad[i] = record[i]; };
            set bad[n - 1] = bad[n - 1] ^^ 1;
            mut reject = tls13::traffic_key[];
            match tls13::derive_traffic_key[secret[..], reject] { Ok[k] => {}, Err[e] => { fail["tamper key setup"]; } };
            match tls13::record_open[reject, bad[0 until (n as u64)], opened[..], kind[..]] {
                Ok[m] => { fail["tampered record accepted"]; },
                Err[e] => { test::check[e == error::CryptoError.AuthenticationFailed, "record tag error"]; test::eq[reject.sequence as i64, 0]; },
            };
            match sender.update[] {
                Ok[k] => { test::eq[sender.sequence as i64, 0]; test::check[!secure::equal[sender.secret[..], secret[..]], "KeyUpdate secret changes"]; },
                Err[e] => { fail["KeyUpdate"]; },
            };
        },
        Err[e] => { fail["record seal"]; },
    };
}

func test_tls13_client_hello[] {
    mut wire: array[u8, 1024];
    match tls13::build_client_hello["bücher.example", wire[..]] {
        Ok[hello] => {
            test::eq[hello.message_len, 9 + (wire[6] as i64) * 65536 + (wire[7] as i64) * 256 + (wire[8] as i64)];
            test::check[wire[0] == 22 && wire[1] == 3 && wire[2] == 1 && wire[5] == 1, "ClientHello framing"];
            test::check[wire[43] == 32 && secure::equal[wire[44 until 76], hello.session_id[..]], "legacy session ID"];
            expr sni_at: i64 = 93;
            expr expected_sni = "xn--bcher-kva.example" as slice[u8];
            test::check[ct::eq[wire[sni_at until (sni_at + (expected_sni.len as i64))], expected_sni], "IDNA SNI A-label"];
            test::check[hello.message_len > 100 && hello.message_len < 1024, "ClientHello size"];
            mut transcript: array[u8, 1024];
            over[i = 0 until ((hello.message_len - 5) as u64)] { set transcript[i] = wire[5 + i]; };
            mut msg: array[u8, 1024];
            match tls13::handshake_message[1, transcript[0 until ((hello.message_len - 5) as u64)], msg[..]] {
                Ok[n] => { test::check[msg[0] == 1 && n == hello.message_len - 1, "handshake message codec"]; },
                Err[e] => { fail["handshake message encode"]; },
            };
        },
        Err[e] => { fail["ClientHello build"]; },
    };
}

func test_tls13_server_hello[] {
    mut client_wire: array[u8, 1024];
    mut client: tls13::ClientHello;
    match tls13::build_client_hello["example.test", client_wire[..]] {
        Ok[h] => { set client = h; },
        Err[e] => { fail["client hello setup"]; return; },
    };
    mut server_private: array[u8, 32];
    over[i = 0 until 32] { set server_private[i] = (0x80 + i) as u8; };
    mut server_public: array[u8, 32];
    match x25519::public_key[server_private[..], server_public[..]] {
        Ok[n] => {},
        Err[e] => { fail["server X25519 public key"]; return; },
    };
    mut msg: array[u8, 128];
    set msg[0] = 2;
    set msg[3] = 118;
    set msg[4] = 3;
    set msg[5] = 3;
    over[i = 0 until 32] { set msg[6 + i] = (i + 1) as u8; };
    set msg[38] = 32;
    over[i = 0 until 32] { set msg[39 + i] = client.session_id[i]; };
    set msg[71] = 0x13;
    set msg[72] = 0x01;
    set msg[73] = 0;
    set msg[74] = 0;
    set msg[75] = 46;
    // supported_versions = TLS 1.3
    set msg[76] = 0;
    set msg[77] = 43;
    set msg[78] = 0;
    set msg[79] = 2;
    set msg[80] = 3;
    set msg[81] = 4;
    // key_share = X25519 server share
    set msg[82] = 0;
    set msg[83] = 51;
    set msg[84] = 0;
    set msg[85] = 36;
    set msg[86] = 0;
    set msg[87] = 29;
    set msg[88] = 0;
    set msg[89] = 32;
    over[i = 0 until 32] { set msg[90 + i] = server_public[i]; };
    match tls13::parse_server_hello[msg[0 until 122], client.session_id[..]] {
        Ok[server] => {
            test::check[server.cipher_suite == 0x1301 && server.session_id_len == 32, "ServerHello selection"];
            mut client_shared: array[u8, 32];
            mut server_shared: array[u8, 32];
            match tls13::shared_secret[client, server, client_shared[..]] {
                Ok[n] => {}, Err[e] => { fail["client shared secret"]; },
            };
            match x25519::shared[server_private[..], client.public_key[..], server_shared[..]] {
                Ok[n] => { test::check[secure::equal[client_shared[..], server_shared[..]], "X25519 shared secret agreement"]; },
                Err[e] => { fail["server shared secret"]; },
            };
            mut bad_session: array[u8, 32];
            test::check[match tls13::parse_server_hello[msg[0 until 122], bad_session[..]] { Ok[x] => false, Err[e] => true; }, "reject session ID mismatch"];
            set msg[87] = 23;
            test::check[match tls13::parse_server_hello[msg[0 until 122], client.session_id[..]] { Ok[x] => false, Err[e] => true; }, "reject unoffered key share"];
        },
        Err[e] => { fail["ServerHello parser"]; },
    };
}

func test_tls13_certificate_verify_input[] {
    mut transcript_hash: array[u8, 32];
    over[i = 0 until 32] { set transcript_hash[i] = i as u8; };
    mut input: array[u8, 160];
    match tls13::certificate_verify_input[transcript_hash[..], input[..]] {
        Ok[n] => {
            test::eq[n, 130];
            over[i = 0 until 64] { test::eq[input[i] as i64, 32]; };
            expr context = "TLS 1.3, server CertificateVerify" as slice[u8];
            test::check[ct::eq[input[64 until (64 + context.len)], context], "CertificateVerify context"];
            test::eq[input[(64 + context.len) as u64] as i64, 0];
            test::check[ct::eq[input[(65 + context.len as i64 as u64) until (n as u64)], transcript_hash[..]], "CertificateVerify transcript hash"];
        },
        Err[e] => { fail["CertificateVerify input"]; },
    };
}

// The nonce XORs every byte of the 64-bit sequence number into the IV; the
// low byte must not trap once the sequence passes 255 (a long stream does).
func test_tls13_nonce_sequence[] {
    mut k = tls13::traffic_key[];
    set k.sequence = 0x0102030405060708;
    expr n = k.nonce[];
    over[i = 0 until 4] { test::eq[n[i] as i64, 0]; };
    over[i = 0 until 8] { test::eq[n[4 + i] as i64, (i as i64) + 1]; };
    set k.sequence = 256;
    expr m = k.nonce[];
    test::eq[m[10] as i64, 1];
    test::eq[m[11] as i64, 0];
}
