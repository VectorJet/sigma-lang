// Test: fs.truncate (ftruncate) shrinks a file to len bytes
// expect-out-raw: 5 1\n

use[std.fs];
use[std.io];
use[std.string];

const[str][out_file] = "test_fs_trunc.txt";
const[str][content]   = "Hello, Sigma!";
const[str][want]      = "Hello";

declare func[main]() return[void] {
    eval string.slen[content];
    expr[clen] = string[len];

    eval fs.write_file[out_file, content, clen];

    // truncate to 5 bytes — needs write access, so open O_RDWR(2)
    eval fs.fopen[out_file, 2, 0];
    eval fs.truncate[5];
    eval fs.close[];

    // read back and verify only "Hello" remains
    vec[byte][rbuf] size[64];
    expr[rp] = addr[rbuf];
    eval fs.fopen[out_file, 0, 0];
    eval fs.fread[rp, 64];
    expr[n] = fs[bytes_read];
    eval fs.close[];

    eval string.streq[want, rp];
    expr[m] = string[result];

    op io.out[int][n];
    op io.out[str][" "];
    op io.out[int][m];
    op io.out[str]["\n"];
}
