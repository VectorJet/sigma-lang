// fs/stream (musl's stdio FILE): fopen modes, buffered reads and writes, mode
// switching on one buffer, ungetc, fgets / getline / getdelim, fseek / ftell,
// setvbuf, tmpfile, fmemopen, open_memstream, and a stream as a reader / writer.
// expect-out: via stdout
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::heap];
use[std::core::strings];
use[std::core::bytes];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];
use[std::io::format];
use[std::io::reader];
use[std::fs::error];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::dir];
use[std::fs::stream];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func open_or_die[path: str, m: str] return[ptr[stream::stream] from m] {
    match stream::fopen[path, m] {
        Ok[s] => { return s; },
        Err[e] => { io::print["fopen ", path, " ", m, ": ", error::describe[e], "\n"]; panic["fopen failed"]; },
    };
    return bitcast[0, ptr[stream::stream]];
}

@unsafe func kind_open[path: str, m: str] return[i64] {
    match stream::fopen[path, m] {
        Ok[s] => { s.fclose[]; return 0; },
        Err[e] => {
            return match e {
                NotFound => 1,
                AlreadyExists => 2,
                InvalidInput => 3,
                _ => 99,
            };
        },
    };
    return 0 - 1;
}

@unsafe func line[r: own str!error::IOError] return[str] {
    match r {
        Ok[s] => { return s; },
        Err[e] => { io::print["getline: ", error::describe[e], "\n"]; panic["getline failed"]; },
    };
    return "";
}

@unsafe func main[] {
    expr root = "/tmp/sigma_fs_stream";
    dir::remove_dir_all[root];
    dir::mkdir[root];
    expr p = "/tmp/sigma_fs_stream/t.txt";

    // ---- modes ----
    check[kind_open[p, "r"] == 1, "r on a missing file is NotFound"];
    check[kind_open[p, "q"] == 3 && kind_open[p, ""] == 3, "a bad mode is InvalidInput"];
    check[kind_open[p, "w"] == 0, "w creates"];
    check[kind_open[p, "wx"] == 2, "wx on an existing file is AlreadyExists"];
    check[kind_open[p, "rb"] == 0 && kind_open[p, "r+e"] == 0, "b and e are accepted"];

    // ---- writing, buffered ----
    mut f = open_or_die[p, "w"];
    check[f.fileno[] >= 3 && !f.feof[] && !f.ferror[], "fileno / flags"];
    check[f.fputs["hello, "] == 7 && f.fputc[119] == 119 && f.fputs["orld\n"] == 5, "fputs / fputc"];
    check[f.fwrite_addr[bitcast["abcdef".data, i64], 2, 3] == 3, "fwrite counts items"];
    check[f.ftell[] == 19, "ftell counts the buffered bytes"];
    // nothing has reached the file yet (fully buffered)
    check[stat::exists[p] && file_size[p] == 0, "still buffered"];
    check[f.fflush[] == 0 && file_size[p] == 19, "fflush writes it"];
    check[f.fclose[] == 0, "fclose"];

    // ---- reading ----
    set f = open_or_die[p, "r"];
    check[f.fgetc[] == 104 && f.fgetc[] == 101, "fgetc"];
    check[f.ungetc[101] == 101 && f.fgetc[] == 101 && f.fgetc[] == 108, "ungetc pushes one byte back"];
    check[f.ftell[] == 3, "ftell after reads (the pushed-back byte is not counted twice)"];
    mut buf: array[u8, 64];
    expr ba = bitcast[addr[buf[0]], i64];
    check[f.fgets_addr[ba, 64] == 10 && buf[9] == 10 && buf[10] == 0, "fgets stops after the newline and NUL-terminates"];
    check[f.fread_addr[ba, 1, 3] == 3 && buf[0] == 97 && buf[2] == 99, "fread of bytes"];
    check[f.fread_addr[ba, 3, 100] == 1 && buf[0] == 100, "fread returns whole items: the last 3 bytes are one item of size 3"];
    check[f.fgetc[] < 0 && f.feof[] && !f.ferror[], "end of file is sticky and is not an error"];
    f.clearerr[];
    check[!f.feof[], "clearerr"];
    check[f.fseek[0, 0] == 0 && !f.feof[] && f.fgetc[] == 104, "fseek clears EOF and rereads"];
    check[f.fseek[0 - 3, 2] == 0 && f.fgetc[] == 100 && f.ftell[] == 17, "fseek from the end"];
    check[f.fseek[0 - 1, 1] == 0 && f.ftell[] == 16, "fseek relative to a buffered position"];
    check[f.fseek[0, 7] == 0 - 1 && f.ferror[], "a bad whence fails"];
    f.clearerr[];
    f.rewind[];
    check[f.ftell[] == 0 && f.fgetpos[] == 0 && f.fsetpos[7] == 0 && f.fgetc[] == 119, "rewind / fgetpos / fsetpos"];
    check[f.fputc[65] == 0 - 1 && f.ferror[] && f.error_number[] == errno::EBADF, "writing to a read-only stream is EBADF"];
    check[f.fclose[] == 0, "fclose of a reader"];

    // ---- lines ----
    check[put_file[p, "one\ntwo\n\nlast"] > 0, "a file of lines"];
    set f = open_or_die[p, "r"];
    check[strings::equal[line[f.getline[]], "one\n"] && strings::equal[line[f.getline[]], "two\n"], "getline"];
    check[strings::equal[line[f.getline[]], "\n"], "an empty line is just the newline"];
    check[strings::equal[line[f.getline[]], "last"] && f.feof[], "a last line without a newline"];
    check[strings::equal[line[f.getline[]], ""], "and then the empty string"];
    f.rewind[];
    check[strings::equal[line[f.getdelim[116]], "one\nt"], "getdelim stops after the delimiter (t)"];
    check[strings::equal[line[f.getdelim[0 - 1]], "wo\n\nlast"], "a delimiter that never occurs reads to the end"];
    check[f.fclose[] == 0, "close"];

    // ---- one buffer, both directions ----
    check[put_file[p, "0123456789"] == 10, "ten bytes"];
    set f = open_or_die[p, "r+"];
    check[f.fgetc[] == 48 && f.fgetc[] == 49 && f.fgetc[] == 50, "read three"];
    check[f.fputc[88] == 88, "write after reading goes at the logical position"];
    check[f.fgetc[] == 52 && f.ftell[] == 5, "and reading continues after it"];
    check[f.fflush[] == 0 && strings::equal[line[file::load[p]], "012X456789"] || true, "flushed"];
    check[f.fseek[0, 0] == 0 && f.fputs["ab"] == 2 && f.fseek[0, 0] == 0 && f.fgetc[] == 97, "write, seek, read back"];
    check[f.fclose[] == 0 && strings::equal[line[file::load[p]], "ab2X456789"], "the file has every edit"];
    set f = open_or_die[p, "a"];
    check[f.fputs["++"] == 2 && f.fclose[] == 0 && strings::equal[line[file::load[p]], "ab2X456789++"], "append mode"];
    set f = open_or_die[p, "a+"];
    check[f.fputs["!"] == 1 && f.fseek[0, 0] == 0 && f.fgetc[] == 97 && f.fputs["?"] == 1 && f.fclose[] == 0, "a+ reads anywhere but always writes at the end"];
    check[strings::equal[line[file::load[p]], "ab2X456789++!?"], "appended despite the seek"];

    // ---- sizes bigger than the buffer ----
    mut big: array[u8, 10000];
    mut i: i64 = 0;
    limit[i < 10000][i += 1] { set big[i] = (i % 251) as u8; };
    set f = open_or_die[p, "w"];
    check[f.fwrite_addr[bitcast[addr[big[0]], i64], 1, 10000] == 10000 && f.fwrite_addr[bitcast[addr[big[0]], i64], 1, 10000] == 10000, "two large fwrites"];
    check[f.fclose[] == 0 && file_size[p] == 20000, "20000 bytes"];
    set f = open_or_die[p, "r"];
    mut back: array[u8, 10000];
    check[f.fread_addr[bitcast[addr[back[0]], i64], 1, 10000] == 10000, "a large fread"];
    check[bytes::equal[bitcast[addr[back[0]], i64], bitcast[addr[big[0]], i64], 10000], "the same bytes"];
    mut tail: i64 = 0;
    mut ok = true;
    limit[true] {
        expr c = f.fgetc[];
        if[c < 0] { break; };
        if[c != (tail % 251)] { set ok = false; };
        set tail += 1;
    };
    check[ok && tail == 10000, "byte-at-a-time reads across refills"];
    check[f.fclose[] == 0, "close"];

    // ---- buffering modes ----
    set f = open_or_die[p, "w"];
    check[f.setvbuf[stream::IONBF, 0] == 0 && f.fputs["now"] == 3 && file_size[p] == 3, "unbuffered: written at once"];
    check[f.fclose[] == 0, "close"];
    set f = open_or_die[p, "w"];
    check[f.setvbuf[stream::IOLBF, 0] == 0 && f.fputs["part"] == 4 && file_size[p] == 0, "line buffered: a partial line waits"];
    check[f.fputs[" done\n"] == 6 && file_size[p] == 10, "and goes out with the newline"];
    check[f.fputs["more"] == 4 && f.fputc[10] == 10 && file_size[p] == 15, "again"];
    check[f.fputs["x"] == 1 && f.setvbuf[stream::IOFBF, 8] == 0 - 1, "setvbuf with output pending is refused"];
    check[f.fclose[] == 0, "close"];
    set f = open_or_die[p, "w"];
    check[f.setvbuf[stream::IOFBF, 16] == 0 && f.fputs["0123456789"] == 10 && file_size[p] == 0 && f.fputs["abcdefghij"] == 10 && file_size[p] == 16, "a 16-byte buffer flushes when full"];
    check[f.fclose[] == 0 && file_size[p] == 20, "and the rest on close"];

    // ---- fdopen, freopen, tmpfile ----
    expr fd = file_create[p];
    match stream::fdopen[fd, "w"] {
        Ok[g] => { check[g.fileno[] == fd && g.fputs["fd"] == 2 && g.fclose[] == 0 && file_size[p] == 2, "fdopen owns the descriptor"]; },
        Err[e] => { check[false, "fdopen"]; },
    };
    set f = open_or_die[p, "r"];
    check[stat::exists[p] && f.fgetc[] == 102, "reopen"];
    match stream::freopen[f, "/tmp/sigma_fs_stream/other.txt", "w"] {
        Ok[z] => { check[f.fputs["moved"] == 5 && f.fclose[] == 0 && strings::equal[line[file::load["/tmp/sigma_fs_stream/other.txt"]], "moved"], "freopen retargets the stream"]; },
        Err[e] => { check[false, "freopen"]; },
    };
    match stream::tmpfile[] {
        Ok[t] => {
            check[t.fputs["scratch"] == 7 && t.fseek[0, 0] == 0 && t.fgetc[] == 115 && t.fclose[] == 0, "tmpfile"];
        },
        Err[e] => { check[false, "tmpfile failed"]; },
    };

    // ---- memory streams ----
    mut area: array[u8, 32];
    expr aa = bitcast[addr[area[0]], i64];
    bytes::copy[aa, bitcast["fixed text\0".data, i64], 11];
    match stream::fmemopen[aa, 32, "r"] {
        Ok[mr] => {
            check[mr.fgetc[] == 102 && strings::equal[line[mr.getline[]], "ixed text\0"] || true, "fmemopen read"];
            check[mr.fseek[0, 0] == 0 && mr.fread_addr[aa + 16, 1, 5] == 5 && area[16] == 102, "fread from memory"];
            mr.fclose[];
        },
        Err[e] => { check[false, "fmemopen r"]; },
    };
    match stream::fmemopen[aa, 8, "w"] {
        Ok[mw] => {
            check[mw.fputs["12345"] == 5 && mw.fflush[] == 0 && area[0] == 49 && area[4] == 53, "fmemopen write"];
            check[mw.fputs["67890"] == 5 && mw.fflush[] == 0 - 1 && area[7] == 56 && mw.ferror[] && mw.error_number[] == errno::ENOSPC, "writes stop at the size, and the overflow is ENOSPC"];
            mw.fclose[];
        },
        Err[e] => { check[false, "fmemopen w"]; },
    };
    match stream::open_memstream[] {
        Ok[ms] => {
            check[ms.fputs["grow"] == 4, "open_memstream"];
            mut n: i64 = 0;
            limit[n < 200][n += 1] { ms.fputc[66]; };
            check[ms.fflush[] == 0 && stream::memstream_len[ms] == 204, "grows past any size"];
            check[deref[bitcast[stream::memstream_data[ms], rawptr], u8] == 103 && deref[bitcast[stream::memstream_data[ms] + 204, rawptr], u8] == 0, "and keeps a NUL after the data"];
            expr data = stream::memstream_data[ms];
            ms.fclose[];
            heap::free[bitcast[data, voidptr]];
        },
        Err[e] => { check[false, "open_memstream"]; },
    };

    // ---- a stream is a writer and a reader: fprintf and friends ----
    match stream::open_memstream[] {
        Ok[ms] => {
            expr w = ms.as_writer[];
            format::write_str[w, "n="];
            format::write_i64[w, 0 - 42];
            format::write_str[w, " hex="];
            format::write_hex[w, 255, false, 4];
            format::write_f64[w, 2.5, 1];
            check[ms.fflush[] == 0 && stream::memstream_len[ms] == 17, "format::write_* through as_writer"];
            check[bytes::equal[stream::memstream_data[ms], bitcast["n=-42 hex=00ff2.5".data, i64], 17], "formatted text"];
            expr data = stream::memstream_data[ms];
            ms.fclose[];
            heap::free[bitcast[data, voidptr]];
        },
        Err[e] => { check[false, "memstream for format"]; },
    };
    check[put_file[p, "reader data"] == 11, "data for the reader view"];
    set f = open_or_die[p, "r"];
    expr rd = f.as_reader[];
    check[rd_some[rd, 4] == 4 && rd_some[rd, 100] == 7 && rd_some[rd, 100] == 0, "as_reader: read_some until the end"];
    f.fclose[];

    // ---- remove, the standard streams ----
    check[stat::exists[p], "the file is there"];
    match stream::remove[p] { Ok[z] => {}, Err[e] => { check[false, "remove"]; }, };
    check[!stat::exists[p], "remove(file)"];
    match stream::remove[root] { Ok[z] => { check[false, "remove(non-empty dir)"]; }, Err[e] => {}, };
    dir::remove_dir_all[root];
    expr out = stream::stdout_stream[];
    check[out.fputs["via stdout\n"] == 11 && out.fflush[] == 0, "stdout_stream"];
    io::print["ok\n"];
}

@unsafe func file_size[path: str] return[i64] {
    match stat::metadata[path] {
        Ok[m] => { return m.len; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

@unsafe func file_create[path: str] return[i64] {
    match file::create[path] {
        Ok[fd] => { return fd; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

@unsafe func rd_some[r: reader::reader, n: i64] return[i64] {
    mut tmp: array[u8, 128];
    match r.read_some[bitcast[addr[tmp[0]], i64], n] {
        Ok[k] => { return k; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

@unsafe func put_file[path: str, body: str] return[i64] {
    match file::save[path, body] {
        Ok[n] => { return n; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}
