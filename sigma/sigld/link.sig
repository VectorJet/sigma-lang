/*
 * sigld — Sigma's linker (book appendix A.10 for its K codes). main.sig is
 * the sigld executable; sig (compiler/cli/sig.sig) runs sigld_main in its
 * own image.
 *
 *   sigld [-o out] [-e entry] [-T script] [--section-start=SEC=ADDR]
 *         [--gc-sections] [--no-incremental] [--flat image]
 *         [-L dir] [-lname] [-v] [--time] input.o ... lib.a ...
 *
 * Links ELF relocatable objects and ar archives for amd64, arm64, rv64 and
 * arm32 into a static ELF executable (and, with --flat, a raw image of the
 * loaded bytes, such as a GBA ROM). The machine comes from the inputs.
 *
 * Incremental linking is the default: the output keeps slack after each
 * input's code and data, and `.OUT.sigld` beside it remembers the layout, so
 * relinking after a few objects changed rewrites only those objects (and the
 * ones that refer to symbols that moved). -T, --gc-sections and
 * --section-start link from scratch every time.
 *
 * See README.md for usage.
 */

use[std::io];
use[std::process::args];
use[std::fs::stat];
use[ld::util];
use[ld::db];
use[ld::input];
use[ld::layout];
use[ld::write];
use[ld::state];
use[ld::script];
use[ld::veneer];
use[ld::merge];
use[ld::dynamic];
use[ld::archive];
use[ld::ehhdr];

mut inputs           = util::Tab[at = 0, n = 0, cap = 0, esz = 16];
mut libdirs          = util::Tab[at = 0, n = 0, cap = 0, esz = 16];
mut config           = util::Buf[at = 0, n = 0, cap = 0];
mut script_path: str = "";
mut t0: i64          = 0;
mut ar_mode: i64     = 0; // --ar: write an archive of the inputs (stopgap, see ld/archive)

func push_str[t: noescape ptr[util::Tab], s: str] {
    expr i = util::tab_add[t];
    expr a = util::tab_addr[t, i];
    util::st64[a, util::str_addr[s]];
    util::st64[a + 8, util::slen[s]];
}

func str_at[t: noescape ptr[util::Tab], i: i64] return[str] {
    expr a = util::tab_addr[t, i];
    return util::sview[util::ld64[a], util::ld64[a + 8]];
}

func usage[] {
    io::eprint[[
        "usage: sigld [-o out] [-e entry] [-T script] [--section-start=SEC=ADDR]\n",
        "             [--gc-sections] [--no-incremental] [--flat image] [-L dir] [-lname]\n",
        "             [-dynamic] [-rpath dir] [--dynamic-linker path]\n",
        "             [-v] [--time] input.o ... lib.a ...\n",
        "       sigld --ar -o lib.a input.o ...\n",
    ]];
}

func conf[s: str] {
    util::buf_str[addr[config], s];
    util::buf_u8[addr[config], 0];
}

// -lname: libname.a in the -L directories
func find_lib[name: str] return[str] {
    if[input::g_want_shared == 1] {
        over[i = 0 until libdirs.n] {
            expr p = util::cat3[str_at[addr[libdirs], i], "/lib", util::cat[name, ".so"]];
            if[stat::exists[p]] {
                return p;
            };
        };
    };
    over[i = 0 until libdirs.n] {
        expr p = util::cat3[str_at[addr[libdirs], i], "/lib", util::cat[name, ".a"]];
        if[stat::exists[p]] {
            return p;
        };
    };
    util::die2[
        "K010",
        util::cat["cannot find -l", name],
        "sigld links static archives (libNAME.a) from the -L directories",
    ];
    return "";
}

func value_of[a: str, key: str] return[str] {
    return util::sview[util::str_addr[a] + (util::slen[key]), util::slen[a] - util::slen[key]];
}

func add_secstart[v: str] {
    // SEC=ADDR
    mut k: i64 = 0;
    limit[k < util::slen[v] && v[k] != 61][k += 1] {};
    if[k >= util::slen[v]] {
        util::die["K017", util::cat["--section-start needs SECTION=ADDRESS: ", v]];
    };
    expr nm = util::sview[util::str_addr[v] + (0), k];
    expr ad = util::parse_num[util::sview[util::str_addr[v] + (k + 1), util::slen[v] - k - 1]];
    if[ad < 0] {
        util::die["K017", util::cat["bad address in --section-start ", v]];
    };
    expr i = util::tab_add[addr[db::secstart]];
    expr p = util::tab_addr[addr[db::secstart], i];
    util::st64[p, util::str_addr[nm]];
    util::st64[p + 8, util::slen[nm]];
    util::st64[p + 16, ad];
}

func parse_args[] {
    expr n     = args::count[];
    mut i: i64 = 1;
    limit[i < n][i += 1] {
        expr a = args::get[i];
        if[util::slen[a] == 0] {
            continue;
        };
        if[a[0] != 45 || util::slen[a] == 1] {
            if[util::slen[ctxq] > 0] {
                set ctxarg = a; // --ctx-query NAME ARG
            } else {
                push_str[addr[inputs], a];
            };
            continue;
        };
        if[util::seq[a, "--ctx-query"] && i + 1 < n] {
            set i += 1;
            set ctxq = args::get[i];
            continue;
        };
        // options that takeit the next argument
        if[util::seq[a, "-o"] || util::seq[a, "-e"] || util::seq[a, "-T"] || util::seq[a, "-L"]
            || util::seq[a, "-l"] || util::seq[a, "--flat"] || util::seq[a, "-z"] || util::seq[a, "-m"]
            || util::seq[a, "--entry"] || util::seq[a, "--script"] || util::seq[a, "--section-start"]
            || util::seq[a, "--dynamic-linker"] || util::seq[a, "-rpath"]
            || util::seq[a, "--rpath"] || util::seq[a, "--runpath"]
            || util::seq[a, "-soname"] || util::seq[a, "--soname"]] {
            if[i + 1 >= n] {
                usage[];
                util::die["K017", util::cat["missing argument to ", a]];
            };
            set i += 1;
            expr v = args::get[i];
            if[util::seq[a, "-l"]] {
                push_str[addr[inputs], find_lib[v]];
                continue;
            };
            conf[a];
            conf[v];
            if[util::seq[a, "-o"]] {
                set db::out_path = v;
            } elif[util::seq[a, "-e"] || util::seq[a, "--entry"]] {
                set db::entry_name  = v;
                set db::entry_given = 1;
            } elif[util::seq[a, "-T"] || util::seq[a, "--script"]] {
                set script_path = v;
            } elif[util::seq[a, "-L"]] {
                push_str[addr[libdirs], v];
            } elif[util::seq[a, "--flat"]] {
                set db::flat_path = v;
            } elif[util::seq[a, "--section-start"]] {
                add_secstart[v];
            } elif[util::seq[a, "--dynamic-linker"]] {
                set db::interp = v;
            } elif[util::seq[a, "-soname"] || util::seq[a, "--soname"]] {
                set db::soname = v;
            } elif[util::seq[a, "-rpath"] || util::seq[a, "--rpath"] || util::seq[a, "--runpath"]] {
                if[util::slen[db::runpath] == 0] {
                    set db::runpath = v;
                } else {
                    set db::runpath = util::cat3[db::runpath, ":", v];
                };
            };
            continue;
        };
        if[util::starts[a, "-l"]] {
            push_str[addr[inputs], find_lib[value_of[a, "-l"]]];
            continue;
        };
        conf[a];
        if[util::starts[a, "-L"]] {
            push_str[addr[libdirs], value_of[a, "-L"]];
        } elif[util::starts[a, "--entry="]] {
            set db::entry_name  = value_of[a, "--entry="];
            set db::entry_given = 1;
        } elif[util::starts[a, "--script="]] {
            set script_path = value_of[a, "--script="];
        } elif[util::starts[a, "--section-start="]] {
            add_secstart[value_of[a, "--section-start="]];
        } elif[util::starts[a, "-Ttext="]] {
            add_secstart[util::cat[".text=", value_of[a, "-Ttext="]]];
        } elif[util::starts[a, "-Tdata="]] {
            add_secstart[util::cat[".data=", value_of[a, "-Tdata="]]];
        } elif[util::starts[a, "--flat="]] {
            set db::flat_path = value_of[a, "--flat="];
        } elif[util::seq[a, "-pie"] || util::seq[a, "--pie"] || util::seq[a, "-static-pie"] || util::seq[a, "--static-pie"]] {
            set db::pie = 1;
        } elif[util::seq[a, "-dynamic"] || util::seq[a, "--dynamic"] || util::seq[a, "-Bdynamic"]] {
            set input::g_want_shared = 1;
        } elif[util::starts[a, "--dynamic-linker="]] {
            set db::interp = value_of[a, "--dynamic-linker="];
        } elif[util::starts[a, "--rpath="]] {
            expr v = value_of[a, "--rpath="];
            if[util::slen[db::runpath] == 0] {
                set db::runpath = v;
            } else {
                set db::runpath = util::cat3[db::runpath, ":", v];
            };
        } elif[util::starts[a, "--runpath="]] {
            expr v = value_of[a, "--runpath="];
            if[util::slen[db::runpath] == 0] {
                set db::runpath = v;
            } else {
                set db::runpath = util::cat3[db::runpath, ":", v];
            };
        } elif[util::starts[a, "--threads="]] {
            set db::threads = util::parse_num[value_of[a, "--threads="]];
            if[db::threads < 1] {
                set db::threads = 1;
            };
        } elif[util::seq[a, "-shared"] || util::seq[a, "--shared"] || util::seq[a, "-Bshareable"]] {
            // a shared library: an ET_DYN that relocates itself (as a static
            // PIE does) and links against other shared libraries
            set db::shared           = 1;
            set db::pie              = 1;
            set input::g_want_shared = 1;
        } elif[util::starts[a, "-soname="] || util::starts[a, "--soname="]] {
            if[util::starts[a, "-soname="]] {
                set db::soname = value_of[a, "-soname="];
            } else {
                set db::soname = value_of[a, "--soname="];
            };
        } elif[util::seq[a, "--ar"]] {
            set ar_mode = 1;
        } elif[util::seq[a, "--no-threads"]] {
            set db::threads = 1;
        } elif[util::seq[a, "--gc-sections"]] {
            set db::gc = 1;
        } elif[util::seq[a, "--no-gc-sections"]] {
            set db::gc = 0;
        } elif[util::seq[a, "--incremental"]] {
            set db::incremental = 1;
        } elif[util::seq[a, "--no-incremental"]] {
            set db::incremental = 0;
        } elif[util::seq[a, "-v"] || util::seq[a, "--verbose"]] {
            set db::verbose = 1;
        } elif[util::seq[a, "--time"]] {
            set db::timing = 1;
        } elif[util::seq[a, "--version"]] {
            io::print["sigld 0.1 (Sigma linker)\n"];
            util::quit[0];
        } elif[util::seq[a, "-h"] || util::seq[a, "--help"]] {
            usage[];
            util::quit[0];
        } elif[util::seq[a, "-static"] || util::seq[a, "-nostdlib"] || util::seq[a, "-no-pie"]
            || util::seq[a, "--no-pie"] || util::seq[a, "-s"] || util::starts[a, "--build-id"]
            || util::starts[a, "-O"] || util::starts[a, "-z"] || util::starts[a, "-m"]] {
            // accepted for compatibility with ld command lines
        } else {
            usage[];
            util::die["K017", util::cat["unknown option ", a]];
        };
    };
}

func phase[name: str] {
    if[db::timing == 1] {
        expr t = util::now_ns[];
        io::eprint[["sigld: ", name, " ", (t - t0) / 1000, " us\n"]];
        set t0 = t;
    };
}

// back to the state right after reading the inputs (a relink that did not fit)
func reset_layout[] {
    over[i = 0 until db::veneers.n] {
        set deref[db::sec[db::veneer[i].sec]].live = 0;
        set deref[db::sec[db::veneer[i].sec]].sz   = 0;
    };
    set db::veneers.n = 0;
    db::reset_layout[];
    over[s = 0 until db::nsecs[]] {
        set db::sec[s].osec = 0 - 1;
    };
    over[g = 0 until db::nglobs[]] {
        set db::glob[g].got   = 0 - 1;
        set db::glob[g].gottp = 0 - 1;
        set db::glob[g].gotgd = 0 - 1;
        set db::glob[g].plt   = 0 - 1;
    };
    set db::gots.n                  = 0;
    set db::plts.n                  = 0;
    set db::sec[db::iplt_sec].live  = 0;
    set db::sec[db::irel_sec].live  = 0;
    set db::sec[db::got_sec].live   = 0;
    set db::sec[db::ehhdr_sec].live = 0;
    over[fi = 0 until db::nfiles[]] {
        set db::file[fi].dirty = 1;
    };
}

// a link from scratch
func layout_full[] {
    if[db::gc == 1] {
        layout::gc_sections[];
    };
    layout::scan_got[false];
    ehhdr::size[];
    dynamic::prepare[];
    if[db::scripted == 1] {
        script::assign[];
    };
    layout::bin_sections[false];
    layout::group_inputs[];
    merge::run[];
    layout::place_all[false];
    place_addresses[];
    // far branches (arm32): add veneers and place again until none are new
    limit[veneer::scan[] > 0] {
        set db::slots.n = 0;
        layout::group_inputs[];
        layout::place_all[false];
        place_addresses[];
    };
}

func place_addresses[] {
    if[db::scripted == 1] {
        script::place[];
    } else {
        layout::assign_addresses[];
    };
}

// a relink inside the kept layout; false if anything does not fit
func layout_reuse[] return[bool] {
    ehhdr::size[];
    if[!layout::bin_sections[true]] {
        return false;
    };
    layout::scan_got[true];
    layout::group_inputs[];
    merge::run[];
    if[!layout::place_all[true]] {
        return false;
    };
    // a relink that would need new veneers links from scratch
    return veneer::scan[] == 0;
}

mut ctxq: str   = "";
mut ctxarg: str = "";

// the linker: the arguments are std::process::args (argument 0 the program)
func sigld_main[] return[i64] {
    set t0 = util::now_ns[];
    parse_args[];
    if[util::slen[ctxq] > 0] {
        expr v = state::query[ctxq, ctxarg];
        if[v < 0] {
            return 1;
        };
        io::print[v, "\n"];
        return 0;
    };
    if[inputs.n == 0] {
        usage[];
        util::die["K017", "no input files"];
    };
    if[ar_mode == 1] {
        if[util::slen[db::out_path] == 0] {
            util::die["K017", "--ar needs -o"];
        };
        archive::write[db::out_path, addr[inputs]];
        return 0;
    };
    over[i = 0 until inputs.n] {
        input::add_input[str_at[addr[inputs], i]];
    };
    input::load_members[];
    if[db::shared == 1] {
        input::import_undefined[];
    };
    if[db::mach == db::M_NONE] {
        util::die["K011", "no objects to link"];
    };
    set db::rela = 1;
    if[db::mach == db::M_ARM32] {
        set db::rela = 0;
    };
    phase["read"];
    layout::set_defaults[];
    if[util::slen[script_path] > 0] {
        set db::scripted = 1;
        script::load[script_path];
    };
    if[db::pie == 1 && db::is64 == 0] {
        util::die["K017", "-static-pie needs a 64-bit target"];
    };
    if[db::shared == 1] {
        set db::dynamic = 1;
    };
    if[db::pie == 1 && db::dynamic == 1 && db::shared == 0] {
        util::die["K017", "-static-pie cannot link shared libraries"];
    };
    if[db::scripted == 1 || db::gc == 1 || db::secstart.n > 0 || db::pie == 1 || db::dynamic == 1] {
        set db::incremental = 0;
    };
    // --section-start addresses
    over[i = 0 until db::secstart.n] {
        expr p                  = util::tab_addr[addr[db::secstart], i];
        expr nm                 = util::sview[util::ld64[p], util::ld64[p + 8]];
        expr o                  = layout::osec_new[nm, 1, 2];
        set db::osec[o].fixed   = 1;
        set db::osec[o].fixaddr = util::ld64[p + 16];
    };
    input::make_internal[];
    mut reuse = false;
    if[db::incremental == 1] {
        set state::config_hash = util::hash_bytes[config.at, config.n];
        set reuse              = state::restore[];
        input::hash_inputs[];
        if[reuse && !layout_reuse[]] {
            set reuse = false;
            if[db::verbose == 1] {
                util::report["note", "K901", "incremental: full link: the changes do not fit the kept layout", ""];
            };
        };
        if[!reuse] {
            reset_layout[];
        };
    } else {
        over[fi = 0 until db::nfiles[]] {
            set db::file[fi].dirty = 1;
        };
    };
    if[!reuse] {
        layout_full[];
    };
    phase["layout"];
    if[db::scripted == 1] {
        script::define[];
    };
    layout::tls_bounds[];
    layout::define_symbols[];
    layout::check_undefined[];
    layout::resolve_entry[];
    if[util::g_errors > 0] {
        util::quit[1];
    };
    write::layout_tail[];
    mut done = false;
    if[reuse] {
        state::mark_moved[];
        set done = write::write_incremental[];
    };
    if[!done] {
        over[fi = 0 until db::nfiles[]] {
            set db::file[fi].dirty = 1;
        };
        write::write_full[];
    };
    phase["write"];
    if[db::incremental == 1] {
        state::save[];
    } else {
        state::forget[];
    };
    if[util::g_errors > 0] {
        return 1;
    };
    return 0;
}
