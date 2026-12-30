// libsig io: writer, reader, buffered, format and terminal.
// stdin: first line
// stdin: second line
// stdin: 7 8
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::core::errors];
use[std::core::strings];
use[std::core::types];
use[std::io::writer];
use[std::io::reader];
use[std::io::buffered];
use[std::io::format];
use[std::io::terminal];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

// the byte count of a successful io call; any error fails the test
func val[r: i64!errors::CoreError] return[i64] {
    match r {
        Ok[n] => { return n; },
        Err[e] => { io::print["io error: ", errors::describe[e], "\n"]; panic["io failed"]; },
    };
    return 0 - 1;
}

@unsafe func main[] {
    // ---- a memory sink as a writer ----
    mut store_buf: array[u8, 256];
    expr sa = bitcast[addr[store_buf[0]], i64];
    mut sk = writer::sink_new[sa, 256];
    expr skp = addr[sk];
    expr w = writer::sink_writer[bitcast[skp, i64]];

    check[val[w.write_str["hello"]] == 5, "write_str"];
    check[val[w.write_byte[33]] == 1, "write_byte"];
    check[val[w.repeat[45, 70]] == 70, "repeat (more than one chunk)"];
    check[skp.used[] == 76, "used"];
    check[strings::starts_with[skp.text[], "hello!---"], "text"];
    skp.clear[];
    check[skp.used[] == 0, "clear"];

    // a full sink: write_all reports the failure, write_some a short count
    mut tiny: array[u8, 4];
    mut ts = writer::sink_new[bitcast[addr[tiny[0]], i64], 4];
    expr tsp = addr[ts];
    expr tw = writer::sink_writer[bitcast[tsp, i64]];
    check[val[tw.write_some[sa, 3]] == 3, "write_some"];
    match tw.write_all[sa, 3] { Ok[n] => { check[false, "full sink accepted"]; }, Err[e] => {}, };

    // the null writer takes everything
    check[val[writer::null_writer[].write_all[sa, 99]] == 99, "null writer"];

    // ---- format ----
    skp.clear[];
    format::write_i64[w, 0];
    format::write_str[w, "|"];
    format::write_i64[w, 0 - 42];
    format::write_str[w, "|"];
    format::write_i64[w, 0 - 9223372036854775807 - 1];
    format::write_str[w, "|"];
    format::write_u64[w, types::u64_max[]];
    check[strings::equal[skp.text[], "0|-42|-9223372036854775808|18446744073709551615"], "integers"];

    skp.clear[];
    format::write_hex[w, 255, false, 1];
    format::write_str[w, " "];
    format::write_hex[w, 255, true, 4];
    format::write_str[w, " "];
    format::write_hex[w, 0, false, 1];
    format::write_str[w, " "];
    format::write_hex[w, types::u64_max[], false, 1];
    check[strings::equal[skp.text[], "ff 00FF 0 ffffffffffffffff"], "hex"];

    skp.clear[];
    format::write_bool[w, true];
    format::write_bool[w, false];
    format::write_char[w, 65];
    format::write_char[w, 233];
    format::write_char[w, 8364];
    format::write_char[w, 128512];
    check[strings::equal[skp.text[], "truefalseAé€😀"], "bool and char"];

    skp.clear[];
    format::write_padded[w, "ab", 5, 32, false];
    format::write_str[w, "|"];
    format::write_padded[w, "ab", 5, 46, true];
    format::write_str[w, "|"];
    format::write_padded[w, "abcdef", 3, 32, false];
    format::write_str[w, "|"];
    format::write_i64_padded[w, 42, 6, 48];
    format::write_str[w, "|"];
    format::write_i64_padded[w, 0 - 7, 4, 32];
    check[strings::equal[skp.text[], "   ab|ab...|abcdef|000042|  -7"], "padding"];

    skp.clear[];
    format::write_f64[w, 3.14159, 2];
    format::write_str[w, " "];
    format::write_f64[w, 0.0 - 0.5, 1];
    format::write_str[w, " "];
    format::write_f64[w, 2.5, 0];
    format::write_str[w, " "];
    format::write_f64[w, 0.999, 2];
    format::write_str[w, " "];
    format::write_f64[w, 1234.5, 3];
    format::write_str[w, " "];
    format::write_f64[w, 0.0, 2];
    check[strings::equal[skp.text[], "3.14 -0.5 3 1.00 1234.500 0.00"], "floats"];

    skp.clear[];
    format::write_f64[w, 1.0e20, 2];
    format::write_str[w, " "];
    format::write_f64[w, 0.0 - 1.0e300, 1];
    format::write_str[w, " "];
    check[strings::starts_with[skp.text[], "1.00e+20 -1.0e+300 "], "scientific"];

    // ---- a memory source as a reader ----
    expr data = "line one\nline two\nlast";
    mut src = reader::source_new[bitcast[data.data, i64], data.len as i64];
    expr srcp = addr[src];
    expr r = reader::source_reader[bitcast[srcp, i64]];
    mut rb: array[u8, 64];
    expr ra = bitcast[addr[rb[0]], i64];
    check[val[r.read_some[ra, 4]] == 4, "read_some"];
    check[srcp.remaining[] == data.len as i64 - 4, "remaining"];
    check[val[r.skip[5]] == 5, "skip"];
    check[val[r.read_exact[ra, 3]] == 3, "read_exact"];
    check[deref[bitcast[ra, rawptr], u8] == 108, "read_exact bytes"];
    srcp.rewind[];
    check[val[r.read_full[ra, 64]] == data.len as i64, "read_full stops at the end"];
    check[val[r.read_some[ra, 8]] == 0, "end of input"];
    srcp.rewind[];
    match r.read_exact[ra, 64] { Ok[n] => { check[false, "read_exact past the end"]; }, Err[e] => {}, };

    // ---- buffered reader: lines ----
    srcp.rewind[];
    mut cache: array[u8, 8];
    mut br = buffered::bufr_new[r, bitcast[addr[cache[0]], i64], 8];
    expr brp = addr[br];
    check[val[brp.read_line_addr[ra, 64]] == 8, "line 1 length"];
    check[strings::equal[view_str[ra, 8], "line one"], "line 1"];
    check[val[brp.peek_byte[]] == 108, "peek"];
    check[val[brp.read_line_addr[ra, 64]] == 8, "line 2 length"];
    check[val[brp.read_line_addr[ra, 64]] == 4, "last line has no newline"];
    check[val[brp.read_line_addr[ra, 64]] == 0 - 1, "end of input is -1"];
    check[val[brp.read_byte[]] == 0 - 1, "read_byte at the end"];

    // a buffered reader is a reader again; reads bigger than the buffer pass through
    srcp.rewind[];
    mut cache2: array[u8, 8];
    mut br2 = buffered::bufr_new[r, bitcast[addr[cache2[0]], i64], 8];
    expr br2p = addr[br2];
    expr r2 = buffered::bufr_reader[bitcast[br2p, i64]];
    check[val[r2.read_full[ra, 64]] == data.len as i64, "buffered reader as a reader"];

    // ---- buffered writer ----
    skp.clear[];
    mut wcache: array[u8, 16];
    mut bw = buffered::bufw_new[w, bitcast[addr[wcache[0]], i64], 16];
    expr bwp = addr[bw];
    expr bww = buffered::bufw_writer[bitcast[bwp, i64]];
    bww.write_str["0123456789"];
    check[bwp.pending[] == 10 && skp.used[] == 0, "buffered, not yet written"];
    bww.write_str["abcdefghij"];           // does not fit: flushes the first ten
    check[skp.used[] == 10 && bwp.pending[] == 10, "flush on overflow"];
    bww.write_str["this one is longer than the buffer"];   // flush, then straight through
    check[bwp.pending[] == 0, "oversized write goes through"];
    check[val[bwp.flush[]] == 0, "flush of nothing"];
    bww.write_str["!"];
    check[val[bwp.flush[]] == 1, "flush"];
    check[strings::equal[skp.text[], "0123456789abcdefghijthis one is longer than the buffer!"], "buffered text"];

    // ---- terminal ----
    skp.clear[];
    terminal::clear_screen[w];
    terminal::cursor_to[w, 3, 14];
    terminal::sgr[w, 30 + terminal::RED];
    terminal::sgr[w, 1];
    terminal::sgr[w, 0];
    terminal::hide_cursor[w];
    terminal::cursor_up[w, 2];
    check[strings::equal[skp.text[], "\x1b[2J\x1b[H\x1b[3;14H\x1b[31m\x1b[1m\x1b[0m\x1b[?25l\x1b[2A"], "ansi"];
    skp.clear[];
    terminal::sync_begin[w];
    terminal::sync_end[w];
    check[strings::equal[skp.text[], "\x1b[?2026h\x1b[?2026l"], "synchronized output markers"];
    // the scoped guard refuses a non-terminal and leave is idempotent
    mut g = terminal::guard_new[];
    expr gp = addr[g];
    match gp.enter[0, 1, true] { Ok[n] => { check[false, "guard entered on a pipe"]; }, Err[e] => {}, };
    check[val[gp.leave[]] == 0, "guard leave without enter"];
    // extra key sequences: page up/down, insert, SS3 F1, CSI F5
    expr seq = "\x1b[5~\x1b[6~\x1b[2~\x1bOP\x1b[15~";
    mut ksrc = reader::source_new[bitcast[seq.data, i64], seq.len as i64];
    mut kr = reader::source_reader[bitcast[addr[ksrc], i64]];
    check[terminal::read_key[kr] == terminal::KEY_PAGE_UP, "key page up"];
    check[terminal::read_key[kr] == terminal::KEY_PAGE_DN, "key page down"];
    check[terminal::read_key[kr] == terminal::KEY_INSERT, "key insert"];
    check[terminal::read_key[kr] == terminal::KEY_F1, "key SS3 F1"];
    check[terminal::read_key[kr] == terminal::KEY_F1 + 4, "key CSI F5"];
    check[terminal::color_level_of[true, "1", "", false, "xterm-256color", ""] == terminal::COLOR_NONE, "NO_COLOR"];
    check[terminal::color_level_of[false, "", "3", true, "", ""] == terminal::COLOR_TRUE, "FORCE_COLOR=3"];
    check[terminal::color_level_of[false, "", "", true, "", ""] == terminal::COLOR_BASIC, "FORCE_COLOR empty"];
    check[terminal::color_level_of[true, "", "0", true, "xterm", ""] == terminal::COLOR_NONE, "FORCE_COLOR=0"];
    check[terminal::color_level_of[false, "", "", false, "xterm-256color", ""] == terminal::COLOR_NONE, "not a tty"];
    check[terminal::color_level_of[true, "", "", false, "dumb", "truecolor"] == terminal::COLOR_NONE, "dumb"];
    check[terminal::color_level_of[true, "", "", false, "xterm", "truecolor"] == terminal::COLOR_TRUE, "COLORTERM"];
    check[terminal::color_level_of[true, "", "", false, "xterm-256color", ""] == terminal::COLOR_256, "256color"];
    check[terminal::color_level_of[true, "", "", false, "xterm", ""] == terminal::COLOR_BASIC, "basic"];
    check[terminal::color_level[0] == terminal::COLOR_NONE || terminal::color_level[0] >= 0, "color_level"];
    check[!terminal::is_tty[0], "stdin is not a terminal here"];
    match terminal::window_size[0] { Ok[s] => { check[false, "size of a non-terminal"]; }, Err[e] => {}, };
    mut rm = terminal::rawmode_new[];
    expr rmp = addr[rm];
    match rmp.enter[0] { Ok[n] => { check[false, "raw mode on a non-terminal"]; }, Err[e] => {}, };
    check[val[rmp.leave[]] == 0, "leave without enter"];

    // ---- real descriptors: stdin lines through a buffered reader, stdout through a writer ----
    mut icache: array[u8, 32];
    mut ib = buffered::bufr_new[reader::stdin[], bitcast[addr[icache[0]], i64], 32];
    expr ibp = addr[ib];
    check[val[ibp.read_line_addr[ra, 64]] == 10, "stdin line 1"];
    check[strings::equal[view_str[ra, 10], "first line"], "stdin text"];
    check[val[ibp.read_line_addr[ra, 64]] == 11, "stdin line 2"];
    check[val[ibp.read_line_addr[ra, 64]] == 3, "stdin line 3"];
    check[strings::equal[view_str[ra, 3], "7 8"], "stdin line 3 text"];
    check[val[ibp.read_line_addr[ra, 64]] == 0 - 1, "stdin end"];
    writer::stdout[].write_str["ok\n"];
}

@unsafe func view_str[at: i64, n: i64] return[str] {
    return view[bitcast[at, ptr[u8]], n] as str;
}
