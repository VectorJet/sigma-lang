/*
 * std/doc/serve — `sig doc serve`: a static file server for a documentation
 * site, by default the Sigma reference (with its playground) that a release
 * ships in share/sigma/reference.
 *
 *   sig doc serve [DIR] [--port N] [--host H]
 *
 *   DIR        the site to serve; default the first of $SIGMA_REFERENCE,
 *              ./build/reference/site (a checkout after
 *              `node tools/reference/site.mjs --run`) and
 *              <sig's dir>/../share/sigma/reference (a release, whether
 *              invoked by path or found on PATH)
 *   --port N   default 8000
 *   --host H   default 127.0.0.1 (0.0.0.0 to serve the network)
 *
 * One request per connection, served in turn; files are streamed in 64 KiB
 * reads, so the playground's large files need no buffer their size. A path
 * with a ".." segment is refused; a directory serves its index.html and a
 * path with no extension tries PATH.html.
 */

use[std::io];
use[std::core::strings];
use[std::collections::text];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::link];
use[std::fs::path];
use[std::net];
use[std::net::tcp];
use[std::http::codec];
use[std::process::args];
use[std::process::env];
use[std::zork];

const USAGE: str = "usage: sig doc serve [DIR] [--port N] [--host H]\n";

// the concatenation, on the heap (it lives until the program ends)
private func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["doc serve: out of memory"]; },
    };
    return "";
}

private func num[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

private func site_ok[dir: str] return[bool] {
    return dir.len > 0 && stat::is_file[cat[[dir, "/index.html"]]];
}

private func site_error[message: str, fix: str] return[i64] {
    mut r = zork::error["D041", message];
    r.banner["Driver"];
    r.fix[fix];
    zork::report[r];
    return 2;
}

// <dir of the running sig, symlinks resolved>/../share/sigma/reference
private func release_site_for[exe: str] return[str] {
    match link::canonicalize[exe] {
        Ok[real] => {
            expr site = cat[[path::dirname[real], "/../share/sigma/reference"]];
            if[site_ok[site]] {
                return site;
            };
        },
        Err[e] => {},
    };
    return "";
}

private func release_site[] return[str] {
    // In a self-contained release, build/tools/doc.runner is a symlink to
    // the sig image. Canonicalizing argv[0] follows it back to bin/sig, even
    // when the user invoked that image as ./bin/sig (not through PATH).
    expr program = args::program[];
    if[strings::contains[program, "/"]] {
        expr site = release_site_for[program];
        if[site.len > 0] {
            return site;
        };
    };

    // When invoked as `sig`, argv[0] is usually just the basename; locate it
    // through PATH, then resolve symlinks before looking beside the binary.
    expr p     = env::get["PATH"];
    mut start  = 0;
    mut i: i64 = 0;
    limit[i <= (p.len as i64)][i += 1] {
        if[i == (p.len as i64) || p[i as u64] == 58] {
            expr d    = p[(start as u64) until (i as u64)];
            set start = i + 1;
            expr exe  = cat[[d, "/sig"]];
            if[d.len > 0 && stat::is_file[exe]] {
                expr site = release_site_for[exe];
                if[site.len > 0] {
                    return site;
                };
            };
        };
    };
    return "";
}

private func default_site[] return[str] {
    expr e = env::get["SIGMA_REFERENCE"];
    if[site_ok[e]] {
        return cat[[e]];
    };
    if[site_ok["build/reference/site"]] {
        return "build/reference/site";
    };
    return release_site[];
}

private func mime[p: str] return[str] {
    expr x = path::extension[p];
    if[x == "html" || x == "htm"] { return "text/html; charset=utf-8"; };
    if[x == "css"] { return "text/css; charset=utf-8"; };
    if[x == "js" || x == "mjs"] { return "text/javascript; charset=utf-8"; };
    if[x == "json"] { return "application/json"; };
    if[x == "wasm"] { return "application/wasm"; };
    if[x == "svg"] { return "image/svg+xml"; };
    if[x == "png"] { return "image/png"; };
    if[x == "ico"] { return "image/x-icon"; };
    if[x == "txt" || x == "md" || x == "sig"] { return "text/plain; charset=utf-8"; };
    return "application/octet-stream";
}

private func hexval[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c as i64) - 48; };
    if[c >= 97 && c <= 102] { return (c as i64) - 87; };
    if[c >= 65 && c <= 70] { return (c as i64) - 55; };
    return 0 - 1;
}

// the request path, %-decoded, into buf: its length, or -1 when it is unsafe
private func clean_path[raw: str, buf: mut slice[u8]] return[i64] {
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[i < (raw.len as i64) && n < (buf.len as i64)][i += 1] {
        mut c = raw[i as u64];
        if[c == 37 && i + 2 < (raw.len as i64)] {
            expr h = hexval[raw[(i + 1) as u64]];
            expr l = hexval[raw[(i + 2) as u64]];
            if[h >= 0 && l >= 0] {
                set c = (h * 16 + l) as u8;
                set i += 2;
            };
        };
        if[c == 0] { return 0 - 1; };
        set buf[n] = c;
        set n += 1;
    };
    expr s = buf[0 until (n as u64)] as str;
    if[s == ".." || strings::starts_with[s, "../"] || strings::ends_with[s, "/.."] || strings::contains[s, "/../"]] {
        return 0 - 1;
    };
    return n;
}

private func send_text[stream: noescape ptr[tcp::TcpStream], status: i64, msg: str] {
    expr head = cat[[
        "HTTP/1.1 ",
        num[status],
        " ",
        codec::status_text[status],
        "\r\nContent-Type: text/plain; charset=utf-8\r\n",
        "Content-Length: ",
        num[msg.len as i64],
        "\r\nConnection: close\r\n\r\n",
        msg,
    ]];
    match stream.write_all[head] {
        Ok[k] => {},
        Err[e] => {},
    };
}

// stream one file; false when it cannot be opened
private func send_file[stream: noescape ptr[tcp::TcpStream], p: str, head_only: bool] return[bool] {
    match file::open[p, 0] {
        Ok[fd] => {
            mut size: i64 = 0;
            match file::file_len[fd] {
                Ok[k] => { set size = k; },
                Err[e] => {
                    file::close[fd];
                    return false;
                },
            };
            expr head = cat[[
                "HTTP/1.1 200 OK\r\nContent-Type: ",
                mime[p],
                "\r\nContent-Length: ",
                num[size],
                "\r\n",
                "Cache-Control: no-cache\r\nConnection: close\r\n\r\n",
            ]];
            match stream.write_all[head] {
                Ok[k] => {},
                Err[e] => {
                    file::close[fd];
                    return true;
                },
            };
            if[!head_only] {
                mut chunk: array[u8, 65536];
                limit {
                    mut got: i64 = 0;
                    match file::read[fd, chunk[..]] {
                        Ok[k] => { set got = k; },
                        Err[e] => { set got = 0; },
                    };
                    if[got <= 0] {
                        break;
                    };
                    match stream.write_all[chunk[0 until (got as u64)]] {
                        Ok[k] => {},
                        Err[e] => { break; },
                    };
                };
            };
            file::close[fd];
            return true;
        },
        Err[e] => { return false; },
    };
    return false;
}

private func serve_one[stream: noescape ptr[tcp::TcpStream], root: str] {
    mut input: array[u8, 16384];
    match codec::read_request[deref[stream], input[..]] {
        Ok[req] => {
            expr head_only = req.method == "HEAD";
            if[!head_only && req.method != "GET"] {
                send_text[stream, 405, "405 Method Not Allowed\n"];
                return;
            };
            mut pbuf: array[u8, 2048];
            expr n = clean_path[req.path[], pbuf[..]];
            if[n <= 0 || pbuf[0] != 47] {
                send_text[stream, 400, "400 Bad Request\n"];
                return;
            };
            mut full = cat[[root, pbuf[0 until (n as u64)] as str]];
            if[stat::is_dir[full]] {
                set full = cat[[full, "/index.html"]];
            } elif[!stat::exists[full] && path::extension[full].len == 0] {
                set full = cat[[full, ".html"]];
            };
            if[!stat::is_file[full] || !send_file[stream, full, head_only]] {
                send_text[stream, 404, "404 Not Found\n"];
            };
        },
        Err[e] => { send_text[stream, 400, "400 Bad Request\n"]; },
    };
}

// sig doc serve ...: args from index `from` on
func run[from: i64] return[i64] {
    mut dir  = "";
    mut port = "8000";
    mut host = "127.0.0.1";
    mut i    = from;
    limit[i < args::count[]][i += 1] {
        expr a = args::get[i];
        if[(a == "--port" || a == "-p") && i + 1 < args::count[]] {
            set i += 1;
            set port = args::get[i];
        } elif[a == "--host" && i + 1 < args::count[]] {
            set i += 1;
            set host = args::get[i];
        } elif[a == "-h" || a == "--help"] {
            io::print[USAGE];
            return 0;
        } elif[strings::starts_with[a, "-"] || dir.len > 0] {
            io::eprint[[cat[["sig doc serve: unexpected argument ", a, "\n", USAGE]]]];
            return 2;
        } else {
            set dir = a;
        };
    };
    if[dir.len == 0] {
        set dir = default_site[];
        if[dir.len == 0] {
            return site_error[
                "No documentation site found",
                "Pass the directory containing index.html: `sig doc serve DIR`, or set SIGMA_REFERENCE.",
            ];
        };
    } elif[!site_ok[dir]] {
        return site_error[
            cat[["The directory '", dir, "' has no index.html"]],
            "Pass the site directory containing index.html, not the index.html file itself.",
        ];
    };
    match net::listen_tcp["tcp", cat[[host, ":", port]]] {
        Ok[listener] => {
            mut l = listener;
            io::print[cat[["sig doc serve: ", dir, " at http://", host, ":", port, "/  (Ctrl-C stops)\n"]]];
            limit {
                match l.accept[] {
                    Ok[accepted] => {
                        mut s = accepted;
                        serve_one[addr[s], dir];
                        s.close[];
                    },
                    Err[e] => {},
                };
            };
        },
        Err[e] => {
            io::eprint[[cat[["sig doc serve: cannot listen on ", host, ":", port, "\n"]]]];
            return 1;
        },
    };
    return 0;
}
