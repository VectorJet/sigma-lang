// Test: `use[std.x as y]` alias on std.fs — exercises the fs[fd] and
// fs[bytes_read] store-field reads through the alias after fopen/fread.
// Deterministic: a fresh process has fds 0-2 open (stdin/stdout/stderr), so
// the first fopen returns fd 3; fread of a 14-byte file gives bytes_read 14.
// expect-out-raw: 3 14\n

use[std.fs as f2];
use[std.io];
use[std.string];

const[str][out_file] = "test_fs_alias.txt";
const[str][content]  = "Hello, Sigma!\n";

declare func[main()] return[void] {
    // write via the alias (fs.write_file -> f2.write_file)
    eval string.slen[content];
    expr[clen] = string[len];
    eval f2.write_file[out_file, content, clen];

    // open via the alias — the fd lands in f2[fd]
    eval f2.fopen[out_file, 0, 0];      // O_RDONLY
    expr[fd] = f2[fd];                  // store-field read via alias

    // read via the alias — the byte count lands in f2[bytes_read]
    vec[byte][rbuf] size[64];
    expr[rp] = addr[rbuf];
    eval f2.fread[rp, 64];
    expr[n] = f2[bytes_read];           // store-field read via alias
    eval f2.close[];

    // print via the real io name (alias + real name coexist)
    op io.out[int][fd];
    op io.out[str][" "];
    op io.out[int][n];
    op io.out[str]["\n"];
}
