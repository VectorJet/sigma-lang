// Test: fs.fopen with O_APPEND + fs.fwrite appends to end of file
// expect-out-raw: 13 1\n

use[std.fs];
use[std.io];
use[std.string];

const[str][out_file] = "test_fs_app.txt";
const[str][first]     = "Hello";
const[str][extra]     = ", Sigma!";
const[str][full]      = "Hello, Sigma!";

declare func[main]() return[void] {
    eval string.slen[first];
    expr[blen] = string[len];
    eval string.slen[extra];
    expr[elen] = string[len];

    // fresh file containing "Hello"
    eval fs.write_file[out_file, first, blen];

    // append ", Sigma!" — O_WRONLY(1) | O_APPEND(1024) = 1025
    eval fs.fopen[out_file, 1025, 0];
    eval fs.fwrite[extra, elen];
    eval fs.close[];

    // read back and verify "Hello, Sigma!"
    vec[byte][rbuf] size[64];
    expr[rp] = addr[rbuf];
    eval fs.fopen[out_file, 0, 0];
    eval fs.fread[rp, 64];
    expr[n] = fs[bytes_read];
    eval fs.close[];

    eval string.streq[full, rp];
    expr[m] = string[result];

    op io.out[int][n];
    op io.out[str][" "];
    op io.out[int][m];
    op io.out[str]["\n"];
}
