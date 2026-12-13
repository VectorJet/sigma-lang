/*
 * sigld/ld/archive — `sigld --ar -o lib.a a.o b.o ...`: write an ar archive.
 *
 * STOPGAP: this exists only so `make` can ship libsig.a before std has an
 * archive/compression module. When std grows one, write libsig.a with it and
 * delete this file and the --ar mode.
 *
 * The output is the GNU ar format with a "//" long-name table. It has no
 * symbol table, because sigld scans members itself (input::add_archive).
 * Every header field other than the name and size is zero, so the same
 * inputs always give the same bytes.
 */

use[std::fs::file];
use[std::fs::link];
use[std::platform::syscall::calls];
use[util];
use[input];

// one fixed-width header field: s, padded with spaces to w
func field[b: noescape ptr[util::Buf], s: str, w: i64] {
    util::buf_str[b, s];
    over[i = util::slen[s] until w] {
        util::buf_u8[b, 32];
    };
}

func header[b: noescape ptr[util::Buf], name: str, size: i64] {
    field[b, name, 16];
    field[b, "0", 12]; // mtime
    field[b, "0", 6];  // uid
    field[b, "0", 6];  // gid
    field[b, "644", 8];
    field[b, util::num_str[size], 10];
    util::buf_u8[b, 96];
    util::buf_u8[b, 10];
}

func write[out: str, paths: noescape ptr[util::Tab]] {
    mut b     = util::buf_new[];
    mut longs = util::buf_new[];
    mut refs  = util::Tab[at = 0, n = 0, cap = 0, esz = 16];
    // names: "base/" in the header when it fits in 16 bytes, else "/<offset>"
    over[i = 0 until paths.n] {
        expr p  = util::tab_addr[paths, i];
        expr nm = util::basename_of[util::sview[util::ld64[p], util::ld64[p + 8]]];
        expr r  = util::tab_addr[addr[refs], util::tab_add[addr[refs]]];
        if[util::slen[nm] + 1 <= 16] {
            expr s = util::keep[util::cat[nm, "/"]];
            util::st64[r, util::str_addr[s]];
            util::st64[r + 8, util::slen[s]];
        } else {
            expr s = util::keep[util::cat["/", util::num_str[longs.n]]];
            util::buf_str[addr[longs], nm];
            util::buf_u8[addr[longs], 47];
            util::buf_u8[addr[longs], 10];
            util::st64[r, util::str_addr[s]];
            util::st64[r + 8, util::slen[s]];
        };
    };
    util::buf_str[addr[b], "!<arch>\n"];
    if[longs.n > 0] {
        header[addr[b], "//", longs.n];
        util::buf_mem[addr[b], longs.at, longs.n];
        if[longs.n % 2 == 1] {
            util::buf_u8[addr[b], 10];
        };
    };
    over[i = 0 until paths.n] {
        expr p     = util::tab_addr[paths, i];
        expr path  = util::sview[util::ld64[p], util::ld64[p + 8]];
        mut n: i64 = 0;
        expr data  = input::map_path[path, addr[n]];
        if[!input::is_elf[data, n]] {
            util::die["K011", util::cat["not an ELF object: ", path]];
        };
        expr r = util::tab_addr[addr[refs], i];
        header[addr[b], util::sview[util::ld64[r], util::ld64[r + 8]], n];
        util::buf_mem[addr[b], data, n];
        if[n % 2 == 1] {
            util::buf_u8[addr[b], 10];
        };
    };
    // a temp file renamed over the output, as for a link
    expr tmp            = util::cat3[out, ".sigld-tmp.", util::num_str[calls::sys_getpid[]]];
    set util::g_cleanup = tmp;
    match file::save[tmp, util::sview[b.at, b.n]] {
        Ok[x] => {},
        Err[e] => { util::die["K021", util::cat["cannot write the archive ", out]]; },
    };
    match link::rename[tmp, out] {
        Ok[x] => {},
        Err[e] => { util::die["K021", util::cat["cannot rename the archive into place: ", out]]; },
    };
    set util::g_cleanup = "";
}
