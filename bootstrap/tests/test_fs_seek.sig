// Test: fs.fseek (SEEK_SET) + fs.fread reads from the seeked position
// expect-out-raw: 3 3 1\n

use[std.fs];
use[std.io];
use[std.string];

const[str][out_file] = "test_fs_seek.txt";
const[str][content]   = "abcdefghij";
const[str][want]      = "def";   // bytes at offsets 3..5

declare func[main]() return[void] {
    eval string.slen[content];
    expr[clen] = string[len];

    eval fs.write_file[out_file, content, clen];

    vec[byte][rbuf] size[64];
    expr[rp] = addr[rbuf];

    eval fs.fopen[out_file, 0, 0];
    eval fs.fseek[3, 0];          // SEEK_SET -> offset 3
    expr[p1] = fs[pos];           // lseek result: 3
    eval fs.fread[rp, 3];         // request exactly 3 bytes
    expr[n] = fs[bytes_read];     // should be 3
    eval fs.close[];

    eval string.streq[want, rp];
    expr[m] = string[result];

    op io.out[int][p1];
    op io.out[str][" "];
    op io.out[int][n];
    op io.out[str][" "];
    op io.out[int][m];
    op io.out[str]["\n"];
}
