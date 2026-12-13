/*
 * tools/pkits/pkitscheck.sig — run std::crypto::x509::verify over the NIST
 * PKITS path-validation vectors (tools/pkits/vectors.txt) with the
 * certificates and CRLs in build/external/pkits (tools/pkits/fetch-refs.sigs).
 *
 *   build/sigc tools/pkits/pkitscheck.sig -o build/pkitscheck && build/pkitscheck [-v]
 *
 * Every test runs as RFC 5280 path validation (Purpose.Any) with hard-fail
 * CRL checking, the vector's initial policy inputs and a fixed instant.
 * Tests that need DSA keys are skipped (DSA is not implemented).
 */
use[std::io];
use[std::fs::file];
use[std::process::args];
use[std::core::strings];
use[std::crypto::x509];

const NOW: str = "20250101000000Z";

// the n-th '|'-separated field of a line
func field[line: str, n: i64] return[str] {
    expr b     = line as slice[u8];
    mut k: i64 = 0;
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i <= (b.len as i64)] {
        if[i == (b.len as i64) || b[i] == 124] {
            if[k == n] { return b[s until i] as str; };
            set k += 1;
            set s = i + 1;
        };
        set i += 1;
    };
    return "";
}

// the n-th ','-separated item of a list ("" past the end)
func item[list: str, n: i64] return[str] {
    expr b = list as slice[u8];
    if[b.len == 0] { return ""; };
    mut k: i64 = 0;
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i <= (b.len as i64)] {
        if[i == (b.len as i64) || b[i] == 44] {
            if[k == n] { return b[s until i] as str; };
            set k += 1;
            set s = i + 1;
        };
        set i += 1;
    };
    return "";
}

func count_items[list: str] return[i64] {
    if[strings::len[list] == 0] { return 0; };
    return strings::count_byte[list, 44] + 1;
}

// append build/external/pkits/<dir>/<name> to buf at `at`; returns the new end or -1
func load_into[dir: str, name: str, buf: mut slice[u8], at: i64] return[i64] {
    mut path: array[u8, 512];
    mut n: i64                = 0;
    expr parts: array[str, 4] = ["build/external/pkits/", dir, "/", name];
    over[p = 0 until 4] {
        expr s = parts[p] as slice[u8];
        over[i = 0 until s.len] { set path[n] = s[i]; set n += 1; };
    };
    match file::load[path[0 until (n as u64)] as str] {
        Ok[data] => {
            expr d = data as slice[u8];
            if[at + (d.len as i64) > (buf.len as i64)] { return 0 - 1; };
            over[i = 0 until d.len] { set buf[(at as u64) + i] = d[i]; };
            return at + (d.len as i64);
        },
        Err[e] => { return 0 - 1; },
    };
}

func main[] return[i64] {
    mut verbose = false;
    if[args::count[] > 1 && strings::equal[args::get[1], "-v"]] { set verbose = true; };
    mut passed: i64  = 0;
    mut failed: i64  = 0;
    mut skipped: i64 = 0;
    match file::load["tools/pkits/vectors.txt"] {
        Ok[text] => {
            expr t      = text as slice[u8];
            mut ls: i64 = 0;
            limit[ls < (t.len as i64)] {
                mut le = ls;
                limit[le < (t.len as i64) && t[le] != 10] { set le += 1; };
                expr line = t[ls until le] as str;
                set ls    = le + 1;
                if[strings::len[line] == 0 || (line as slice[u8])[0] == 35] { continue; };
                expr name     = field[line, 0];
                expr want     = strings::equal[field[line, 1], "1"];
                expr chain    = field[line, 2];
                expr crl_list = field[line, 3];
                expr pols     = field[line, 4];
                if[strings::contains[name, "DSA"]] {
                    set skipped += 1;
                    continue;
                };
                mut der: array[u8, 65536];
                mut certs: array[x509::Certificate, 16];
                expr nc       = count_items[chain];
                mut used: i64 = 0;
                mut ok        = true;
                // certs[0] is the leaf (last in the vector), the anchor last
                over[k = 0 until (nc as u64)] {
                    expr fname = item[chain, nc - 1 - (k as i64)];
                    expr end   = load_into["certs", fname, der[..], used];
                    if[end < 0] { set ok = false; break; };
                    mut c = x509::certificate[];
                    match x509::parse_at[der[..], used, c] {
                        Ok[n] => {},
                        Err[e] => { set ok = false; },
                    };
                    set certs[k] = c;
                    set used     = end;
                };
                mut status = x509::Status.Malformed;
                if[ok] {
                    set certs[nc - 1].trusted = true;
                    mut crls: array[u8, 65536];
                    mut cu: i64 = 0;
                    over[k = 0 until (count_items[crl_list] as u64)] {
                        expr end = load_into["crls", item[crl_list, k as i64], crls[..], cu];
                        if[end >= 0] { set cu = end; };
                    };
                    mut pol: array[u8, 256];
                    mut pn: i64 = 0;
                    over[k = 0 until (count_items[pols] as u64)] {
                        expr p = item[pols, k as i64];
                        if[!strings::equal[p, "any"]] {
                            expr oid: array[
                                u8,
                                12,
                            ] = [0x06, 0x0a, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x02, 0x01, 0x30, 0x00];
                            over[i = 0 until 12] { set pol[pn + i] = oid[i]; };
                            set pol[pn + 11] = ((p as slice[u8])[0] - 48) as u8;
                            set pn += 12;
                        };
                    };
                    mut opts                        = x509::options[NOW];
                    set opts.purpose                = x509::Purpose.Any;
                    set opts.revocation             = x509::RevocationMode.HardFail;
                    set opts.crls                   = crls[0 until (cu as u64)] as str;
                    set opts.initial_policies       = pol[0 until (pn as u64)] as str;
                    set opts.policy_mapping_inhibit = strings::equal[field[line, 5], "1"];
                    set opts.explicit_policy        = strings::equal[field[line, 6], "1"];
                    set opts.any_policy_inhibit     = strings::equal[field[line, 7], "1"];
                    set status                      = x509::verify[der[0 until (used as u64)], certs[..], nc, opts];
                };
                expr got = status == x509::Status.Valid;
                if[got == want] {
                    set passed += 1;
                    if[verbose] { io::print["ok   ", name, "\n"]; };
                } else {
                    set failed += 1;
                    if[want] {
                        io::print["FAIL ", name, ": expected valid, got ", x509::status_name[status], "\n"];
                    } else {
                        io::print["FAIL ", name, ": expected invalid, got valid\n"];
                    };
                };
            };
        },
        Err[e] => {
            io::print["pkits: cannot read tools/pkits/vectors.txt\n"];
            return 2;
        },
    };
    io::println[[passed, " passed; ", failed, " failed; ", skipped, " skipped (DSA)"]];
    if[failed > 0] { return 1; };
    return 0;
}
