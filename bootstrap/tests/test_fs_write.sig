// Test: fs.write_file — create/overwrite a file, write bytes, read back
// expect-out-raw: 14 14 1\n

use[std.fs];
use[std.io];
use[std.string];

const[str][out_file] = "test_fs_out.txt";
const[str][content]   = "Hello, Sigma!\n";

declare func[main]() return[void] {
    // length of content (14 bytes including newline)
    eval string.slen[content];
    expr[clen] = string[len];

    // write_file: O_WRONLY|O_CREAT|O_TRUNC + explicit ftruncate(0) + write + close
    eval fs.write_file[out_file, content, clen];
    expr[w] = fs[bytes_written];

    // read it back with fopen/fread
    vec[byte][rbuf] size[64];
    expr[rp] = addr[rbuf];
    eval fs.fopen[out_file, 0, 0];   // O_RDONLY
    eval fs.fread[rp, 64];
    expr[n] = fs[bytes_read];
    eval fs.close[];

    // verify content matches
    eval string.streq[content, rp];
    expr[m] = string[result];

    op io.out[int][w];
    op io.out[str][" "];
    op io.out[int][n];
    op io.out[str][" "];
    op io.out[int][m];
    op io.out[str]["\n"];
}
