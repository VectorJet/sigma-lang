#!/usr/bin/env python3
"""tools/x509/genfixtures.py — regenerate the DER fixtures block in
tests/integration/libsig-unit/crypto_x509_pki_test.sig (dev only; needs
the `cryptography` package). Every fixture is valid 2026-01-01..2036-01-01;
the tests validate at 2026-11-25T12:00:00Z.

  python3 -I tools/x509/genfixtures.py
"""
import datetime, struct, hashlib
from cryptography import x509
from cryptography.x509.oid import NameOID, ExtendedKeyUsageOID, ObjectIdentifier
from cryptography.x509 import ocsp
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa, ec, padding

T0 = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
T1 = datetime.datetime(2036, 1, 1, tzinfo=datetime.timezone.utc)
NOW = datetime.datetime(2026, 11, 25, 12, 0, tzinfo=datetime.timezone.utc)
SCT_OID = ObjectIdentifier("1.3.6.1.4.1.11129.2.4.2")
DER = serialization.Encoding.DER
SPKI = serialization.PublicFormat.SubjectPublicKeyInfo

def name(cn):
    return x509.Name([x509.NameAttribute(NameOID.COUNTRY_NAME, "US"),
                      x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Sigma Test"),
                      x509.NameAttribute(NameOID.COMMON_NAME, cn)])

def builder(subject, issuer, key, serial):
    return (x509.CertificateBuilder().subject_name(subject).issuer_name(issuer)
            .public_key(key.public_key()).serial_number(serial)
            .not_valid_before(T0).not_valid_after(T1)
            .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), False))

def ca_ext(b, issuer_key, path_len=None):
    return (b.add_extension(x509.BasicConstraints(ca=True, path_length=path_len), True)
             .add_extension(x509.KeyUsage(False, False, False, False, False, True, True, False, False), True)
             .add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(issuer_key.public_key()), False))

def leaf_ext(b, issuer_key, sans):
    return (b.add_extension(x509.BasicConstraints(ca=False, path_length=None), True)
             .add_extension(x509.KeyUsage(True, False, False, False, False, False, False, False, False), True)
             .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]), False)
             .add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(issuer_key.public_key()), False)
             .add_extension(x509.SubjectAlternativeName(sans), False))

def ms(t):
    return int(t.timestamp() * 1000)

def sct(log_key, entry, ts):
    """one TLS-encoded SCT (RFC 6962 §3.2) for `entry` (entry_type || signed entry)"""
    log_id = hashlib.sha256(log_key.public_key().public_bytes(DER, SPKI)).digest()
    signed = b"\x00\x00" + struct.pack(">Q", ts) + entry + b"\x00\x00"
    if isinstance(log_key, ec.EllipticCurvePrivateKey):
        sig = log_key.sign(signed, ec.ECDSA(hashes.SHA256())); algs = b"\x04\x03"
    else:
        sig = log_key.sign(signed, padding.PKCS1v15(), hashes.SHA256()); algs = b"\x04\x01"
    body = b"\x00" + log_id + struct.pack(">Q", ts) + b"\x00\x00" + algs + struct.pack(">H", len(sig)) + sig
    return struct.pack(">H", len(body)) + body

def sct_list(items):
    blob = b"".join(items)
    return struct.pack(">H", len(blob)) + blob

def u24(b):
    return struct.pack(">I", len(b))[1:] + b

out = {}
# ── chain A: RSA root -> (RSA-PSS) RSA intermediate -> (sha384WithRSA) P-256 leaf
root_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
int_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
leaf_key = ec.generate_private_key(ec.SECP256R1())
log1 = ec.generate_private_key(ec.SECP256R1())
log2 = rsa.generate_private_key(public_exponent=65537, key_size=2048)
log3 = ec.generate_private_key(ec.SECP256R1())  # untrusted log
root = ca_ext(builder(name("Sigma PKI Root"), name("Sigma PKI Root"), root_key, 1), root_key).sign(root_key, hashes.SHA256())
inter = ca_ext(builder(name("Sigma PKI Intermediate"), root.subject, int_key, 2), root_key, 0).sign(
    root_key, hashes.SHA256(), rsa_padding=padding.PSS(padding.MGF1(hashes.SHA256()), 32))
sans = [x509.DNSName("xn--bcher-kva.example"), x509.DNSName("*.wild.example"),
        x509.IPAddress(__import__("ipaddress").ip_address("10.0.0.1"))]
pre = leaf_ext(builder(name("Sigma PKI Leaf"), inter.subject, leaf_key, 0x1001), int_key, sans)
pre_cert = pre.sign(int_key, hashes.SHA384())
ikh = hashlib.sha256(int_key.public_key().public_bytes(DER, SPKI)).digest()
ts = ms(NOW) - 86400000
precert_entry = b"\x00\x01" + ikh + u24(pre_cert.tbs_certificate_bytes)
embedded = sct_list([sct(log1, precert_entry, ts), sct(log3, precert_entry, ts)])

def der_octets(b):
    n = len(b)
    if n < 128: hdr = bytes([n])
    elif n < 256: hdr = bytes([0x81, n])
    else: hdr = bytes([0x82, n >> 8, n & 255])
    return b"\x04" + hdr + b

# the final leaf: the same TBS plus the SCT list extension at the end
leaf = pre.add_extension(x509.UnrecognizedExtension(SCT_OID, der_octets(embedded)), False).sign(int_key, hashes.SHA384())
assert leaf.tbs_certificate_bytes != pre_cert.tbs_certificate_bytes
tls_scts = sct_list([sct(log2, b"\x00\x00" + u24(leaf.public_bytes(DER)), ts)])

# OCSP: issuer-signed good/revoked, and a delegated responder
def ocsp_resp(cert, issuer, signer_cert, signer_key, status, extra=None, alg=hashes.SHA1()):
    b = ocsp.OCSPResponseBuilder().add_response(
        cert=cert, issuer=issuer, algorithm=alg, cert_status=status,
        this_update=NOW - datetime.timedelta(hours=1), next_update=NOW + datetime.timedelta(days=3),
        revocation_time=(NOW - datetime.timedelta(days=1)) if status == ocsp.OCSPCertStatus.REVOKED else None,
        revocation_reason=x509.ReasonFlags.key_compromise if status == ocsp.OCSPCertStatus.REVOKED else None,
    ).responder_id(ocsp.OCSPResponderEncoding.HASH, signer_cert)
    if extra: b = b.certificates(extra)
    return b.sign(signer_key, hashes.SHA256()).public_bytes(DER)

resp_key = ec.generate_private_key(ec.SECP256R1())
responder = (builder(name("Sigma PKI OCSP Responder"), inter.subject, resp_key, 0x2001)
    .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.OCSP_SIGNING]), False)
    .add_extension(x509.KeyUsage(True, False, False, False, False, False, False, False, False), True)
    .add_extension(x509.OCSPNoCheck(), False)
    .sign(int_key, hashes.SHA256()))
rogue_key = ec.generate_private_key(ec.SECP256R1())
rogue = (builder(name("Sigma PKI Rogue Responder"), name("Sigma PKI Rogue Responder"), rogue_key, 0x2002)
    .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.OCSP_SIGNING]), False).sign(rogue_key, hashes.SHA256()))
out["OCSP_GOOD"] = ocsp_resp(leaf, inter, inter, int_key, ocsp.OCSPCertStatus.GOOD)
out["OCSP_REVOKED"] = ocsp_resp(leaf, inter, inter, int_key, ocsp.OCSPCertStatus.REVOKED, alg=hashes.SHA256())
out["OCSP_DELEGATED"] = ocsp_resp(leaf, inter, responder, resp_key, ocsp.OCSPCertStatus.GOOD, [responder])
out["OCSP_ROGUE"] = ocsp_resp(leaf, inter, rogue, rogue_key, ocsp.OCSPCertStatus.GOOD, [rogue])
out["OCSP_INTER_GOOD"] = ocsp_resp(inter, root, root, root_key, ocsp.OCSPCertStatus.GOOD)

# CRLs from the intermediate (revoking the leaf) and the root (empty)
def crl(issuer_cert, key, serials):
    b = (x509.CertificateRevocationListBuilder().issuer_name(issuer_cert.subject)
         .last_update(NOW - datetime.timedelta(days=1)).next_update(NOW + datetime.timedelta(days=7))
         .add_extension(x509.CRLNumber(7), False))
    for sn in serials:
        b = b.add_revoked_certificate(x509.RevokedCertificateBuilder().serial_number(sn)
            .revocation_date(NOW - datetime.timedelta(days=2)).build())
    return b.sign(key, hashes.SHA256()).public_bytes(DER)
out["CRL_INTER_REVOKES_LEAF"] = crl(inter, int_key, [0x1001])
out["CRL_INTER_EMPTY"] = crl(inter, int_key, [0x9999])
out["CRL_ROOT_EMPTY"] = crl(root, root_key, [])

out["CT_LOGS"] = log1.public_key().public_bytes(DER, SPKI) + log2.public_key().public_bytes(DER, SPKI)
out["TLS_SCTS"] = tls_scts
out["CHAIN_A"] = leaf.public_bytes(DER) + inter.public_bytes(DER) + root.public_bytes(DER)

# ── chain B: P-384 root with name constraints, ECDSA-SHA384 leaves
nc_key = ec.generate_private_key(ec.SECP384R1())
import ipaddress
nc_root = (builder(name("Sigma NC Root"), name("Sigma NC Root"), nc_key, 1)
    .add_extension(x509.BasicConstraints(ca=True, path_length=None), True)
    .add_extension(x509.KeyUsage(False, False, False, False, False, True, True, False, False), True)
    .add_extension(x509.NameConstraints(
        permitted_subtrees=[x509.DNSName("example"), x509.IPAddress(ipaddress.ip_network("10.0.0.0/8"))],
        excluded_subtrees=[x509.DNSName("bad.example")]), True)
    .sign(nc_key, hashes.SHA384()))
def nc_leaf(serial, cn, sans):
    k = ec.generate_private_key(ec.SECP256R1())
    b = (builder(name(cn), nc_root.subject, k, serial)
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), True)
        .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]), False))
    if sans:
        b = b.add_extension(x509.SubjectAlternativeName(sans), False)
    return b.sign(nc_key, hashes.SHA384()).public_bytes(DER)
out["NC_ROOT"] = nc_root.public_bytes(DER)
out["NC_OK"] = nc_leaf(11, "ok", [x509.DNSName("ok.example"), x509.IPAddress(ipaddress.ip_address("10.1.2.3"))])
out["NC_EXCLUDED"] = nc_leaf(12, "bad", [x509.DNSName("x.bad.example")])
out["NC_OUTSIDE_IP"] = nc_leaf(13, "ip", [x509.DNSName("ip.example"), x509.IPAddress(ipaddress.ip_address("192.168.1.1"))])
out["NC_CN_ONLY"] = nc_leaf(14, "legacy.example", [])
out["NC_CN_EXCLUDED"] = nc_leaf(15, "legacy.bad.example", [])

lines = ["// BEGIN FIXTURES (generated by tools/x509/genfixtures.py; do not edit)"]
for k, v in out.items():
    lines.append('expr %s: str = "%s";' % (k, v.hex()))
lines.append("// END FIXTURES")
path = "tests/integration/libsig-unit/crypto_x509_pki_test.sig"
text = open(path).read()
a = text.index("// BEGIN FIXTURES"); b = text.index("// END FIXTURES") + len("// END FIXTURES")
open(path, "w").write(text[:a] + "\n".join(lines) + text[b:])
print({k: len(v) for k, v in out.items()})
