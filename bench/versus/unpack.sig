/*
 * unpack gz|gz4k|zst FILE SIZE — see unpack.c. The 4k form gives
 * std::comp::stream a file behind a 4096-byte buffer. std has no zstd over
 * a stream, so there is no zst4k.
 */
use[std::io];
use[std::time];
use[std::script];
use[std::fs::file];
use[std::io::reader];
use[std::io::writer];
use[std::io::buffered];
use[std::alloc::heap];
use[std::core::strings];
use[std::comp::gzip];
use[std::comp::zstd];
use[std::comp::stream];

func main[] return[i64!_] {
    expr kind = script::arg[0];
    expr size = strings::parse_i64[script::arg[2]]?;
    mut total = 0;
    mut t0    = 0;
    if[kind == "gz4k"] {
        expr fd = file::open[script::arg[1], 0]?;
        mut window: array[u8, 32768];
        mut chunk: array[u8, 4096];
        set t0 = time::nanos[];
        @unsafe {
            mut b          = buffered::bufr_new[reader::fd_reader[fd], bitcast[addr[chunk[0]], i64], 4096];
            expr from_file = buffered::bufr_reader[bitcast[addr[b], i64]];
            set total      = stream::gzip_decompress_io[from_file, writer::null_writer[], window[..]]?;
        };
    } else {
        expr src = file::load[script::arg[1]]?;
        @unsafe {
            mut dst = view[bitcast[heap::malloc[size]?, ptr[u8]], size] as mut slice[u8];
            over[i = 0 until size] { set dst[i] = 1; };
            set t0 = time::nanos[];
            if[kind == "gz"] {
                set total = gzip::decompress[src[..] as slice[u8], dst]?;
            } elif[kind == "zst"] {
                set total = zstd::decompress[src[..] as slice[u8], dst]?;
            } else {
                panic["no such codec"];
            };
        };
    };
    expr ns = time::nanos[] - t0;
    io::print[ns, " ", total, "\n"];
    if[total != size] {
        return Ok[1];
    };
    return Ok[0];
}
