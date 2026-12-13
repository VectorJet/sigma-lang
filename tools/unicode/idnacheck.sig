/*
 * tools/unicode/idnacheck.sig — std::text::idna::to_ascii against the UTS #46
 * conformance file build/external/unicode/IdnaTestV2.txt (toAsciiN columns, every
 * check enabled: CheckHyphens, CheckBidi, CheckJoiners, UseSTD3ASCIIRules,
 * VerifyDnsLength).
 *
 *   build/sigc tools/unicode/idnacheck.sig -o build/idnacheck && build/idnacheck [-v]
 */
use[std::io];
use[std::fs::file];
use[std::process::args];
use[std::core::strings];
use[std::text::idna];

// column n of a test line, trimmed, with \uXXXX / \x{X} escapes expanded
func column[line: slice[u8], n: i64, out: mut slice[u8]] return[i64] {
    mut k: i64 = 0;
    mut s: i64 = 0;
    mut e: i64 = 0;
    mut i: i64 = 0;
    mut found  = false;
    limit[i <= (line.len as i64)] {
        if[i == (line.len as i64) || line[i] == 59 || line[i] == 35] {
            if[k == n] { set e = i; set found = true; break; };
            if[i < (line.len as i64) && line[i] == 35] { break; };
            set k += 1;
            set s = i + 1;
        };
        set i += 1;
    };
    if[!found] { return 0 - 1; };
    limit[s < e && (line[s] == 32 || line[s] == 9)] { set s += 1; };
    limit[e > s && (line[e - 1] == 32 || line[e - 1] == 9)] { set e -= 1; };
    mut o: i64 = 0;
    mut p      = s;
    limit[p < e] {
        if[line[p] == 92 && p + 1 < e && (line[p + 1] == 117 || line[p + 1] == 120)] {
            mut q    = p + 2;
            mut stop = q + 4;
            if[line[p + 1] == 120] { set q = p + 3; set stop = q; limit[stop < e && line[stop] != 125] { set stop += 1; }; };
            mut cp: u32 = 0;
            limit[q < stop] {
                expr c     = line[q];
                mut d: u32 = 0;
                if[c >= 48 && c <= 57] { set d = (c - 48) as u32; }
                elif[c >= 65 && c <= 70] { set d = (c - 55) as u32; }
                else { set d = (c - 87) as u32; };
                set cp = cp * 16 + d;
                set q += 1;
            };
            mut one: array[u32, 1] = [cp];
            expr w                 = idna::encode_utf8[one[..], out[(o as u64) until out.len]];
            if[w < 0] { return 0 - 1; };
            set o += w;
            set p = stop;
            if[line[p - 1] != 125 && p < e && line[p] == 125] { set p += 1; };
        } else {
            set out[o] = line[p];
            set o += 1;
            set p += 1;
        };
    };
    if[o == 2 && out[0] == 34 && out[1] == 34] { return 0; };
    return o;
}

func main[] return[i64] {
    mut verbose = false;
    if[args::count[] > 1 && strings::equal[args::get[1], "-v"]] { set verbose = true; };
    mut passed: i64 = 0;
    mut failed: i64 = 0;
    match file::load["build/external/unicode/IdnaTestV2.txt"] {
        Ok[text] => {
            expr t      = text as slice[u8];
            mut ls: i64 = 0;
            limit[ls < (t.len as i64)] {
                mut le = ls;
                limit[le < (t.len as i64) && t[le] != 10] { set le += 1; };
                expr line = t[ls until le];
                set ls    = le + 1;
                if[line.len == 0 || line[0] == 35] { continue; };
                mut src: array[u8, 1024];
                mut uni: array[u8, 1024];
                mut ust: array[u8, 256];
                mut asc: array[u8, 1024];
                mut ast: array[u8, 256];
                expr ns  = column[line, 0, src[..]];
                mut nu   = column[line, 1, uni[..]];
                expr nus = column[line, 2, ust[..]];
                mut na   = column[line, 3, asc[..]];
                mut nas  = column[line, 4, ast[..]];
                if[ns < 0] { continue; };
                // blank toUnicode = source; blank toAsciiN = toUnicode
                if[nu == 0 && !(line.len > 0 && strings::contains[line as str, "; \"\";"])] {
                    over[i = 0 until (ns as u64)] { set uni[i] = src[i]; };
                    set nu = ns;
                };
                if[na == 0] {
                    over[i = 0 until (nu as u64)] { set asc[i] = uni[i]; };
                    set na = nu;
                };
                mut want_err = false;
                if[nas > 0] {
                    set want_err = nas > 2;
                } else {
                    set want_err = nus > 2;
                };
                mut out: array[u8, 1024];
                mut got_err = false;
                mut n: i64  = 0;
                match idna::to_ascii[src[0 until (ns as u64)] as str, out[..]] {
                    Ok[k] => { set n = k; },
                    Err[e] => { set got_err = true; },
                };
                mut ok = got_err == want_err;
                if[ok && !got_err] {
                    expr exp = asc[0 until (na as u64)];
                    if[(exp.len as i64) != n] { set ok = false; } else {
                        over[i = 0 until exp.len] { if[exp[i] != out[i]] { set ok = false; }; };
                    };
                };
                if[ok] {
                    set passed += 1;
                } else {
                    set failed += 1;
                    if[verbose] {
                        if[got_err] {
                            io::print["FAIL ", line as str, "\n     got an error\n"];
                        } else {
                            io::print["FAIL ", line as str, "\n     got ", out[0 until (n as u64)] as str, "\n"];
                        };
                    };
                };
            };
        },
        Err[e] => {
            io::print["idnacheck: cannot read build/external/unicode/IdnaTestV2.txt\n"];
            return 2;
        },
    };
    io::println[[passed, " passed; ", failed, " failed"]];
    if[failed > 0] { return 1; };
    return 0;
}
