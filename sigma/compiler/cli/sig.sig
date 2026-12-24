/*
 * compiler/cli/sig.sig — `sig`, the whole toolchain in one executable
 * (tools/sig/link.sh): sigc with sigil and sigcc linked into its image
 * (sigma/sig) and sigld compiled into it (sigma/sigld/link.sig). It
 * carries the runtime and std's sources too (zstd-packed), unpacked on first
 * use outside a checkout (unpack_tree).
 * `sig sigil ...`, `sig cc ...` and `sig ld ...` (or the image run under
 * the name sigil, sigcc or sigld) are those tools; anything else is sigc.
 * sigc's own runs of the tools fork and call them in the child, no exec.
 */

use[std::process::args];
use[std::platform::syscall::calls];
use[cstr_at, cstr_len, err_cstr from sigma::compiler::core::rt];
use[fe_run from sigma::compiler::cli::main];
use[cli_help_as_sig from sigma::compiler::cli::help];
use[drv_preset_root, drv_preset_self, drv_set_inproc from sigma::compiler::driver::driver];
use[std::alloc::heap];
use[alloc_slice from std::alloc::allocator];
use[std::comp::zstd];
use[sigld_main from sigma::sigld::link];
use[std::build::executor];
use[std::test::harness];
use[std::fmt::source];
use[std::nit::runner];
use[std::doc];
use "../../sig/sig.h";

// std::process::args reads what the runtime recorded at start; a tool run
// inside sig sees its own argv instead
func set_args[argc: i64, argv: i64] = @sigil {
    %n = arg argc
    %a = arg argv
    %v = bitcast i64 %a to ptr(ptr(u8))
    call void @__sigma_args_set(i64 %n, ptr(ptr(u8)) %v)
    ret void
};

// the packed tree unpacked and written out where sig_root_find named it;
// 1 when it is in place
#[unsafe_ffi]
// the tree's bytes are sig's own read-only data, of the length C reports
func unpack_tree[] return[i64] {
    @unsafe {
        expr n   = sig::sig_tree_raw_len[];
        expr src = view[bitcast[sig::sig_tree_packed[], ptr[u8]], sig::sig_tree_packed_len[]];
        match alloc_slice[u8][heap::default_allocator[], n] {
            Ok[buf] => {
                match zstd::decompress[src, buf] {
                    Ok[k] => {
                        return (sig::sig_root_unpack[bitcast[addr[buf[0]], rawptr], k] == 0) as i64;
                    },
                    Err[e] => {},
                };
            },
            Err[e] => {},
        };
        return 0;
    };
}

// sigld on argc / argv, then the process ends with its status
func run_sigld[argc: i64, argv: i64] {
    set_args[argc, argv];
    calls::sys_exit_group[sigld_main[]];
}

#[unsafe_ffi]
// argv is drv_spawn's NULL-terminated argument array
func inproc[argv: i64, env: i64] {
    @unsafe {
        sig::sig_tool_child[bitcast[argv, rawptr], cstr_at[env]];
        if[sig::sig_is_sigld[bitcast[argv, rawptr]] != 0] {
            mut n: i64 = 0;
            limit[deref[bitcast[argv + n * 8, ptr[i64]]] != 0][n += 1] {};
            run_sigld[n, argv];
        };
    };
}

#[unsafe_ffi]
// hands the process arguments to the tools
func main[] return[i64] {
    @unsafe {
        if[sig::sig_root_find[] == 1 && unpack_tree[] == 0] {
            err_cstr["sig: cannot unpack its standard library\n"];
        };
        // no /proc and no AT_EXECFN: the driver falls back on argv[0]
        if[cstr_len[sig::sig_self[]] > 0] {
            drv_preset_self[sig::sig_self[]];
        };
        drv_preset_root[sig::sig_root_path[]];
        expr argc = args::count[];
        expr argv = args::argv_addr[];
        expr rc   = sig::sig_tool_main[argc, bitcast[argv, rawptr]];
        if[rc >= 0] {
            return rc;
        };
        expr r = sig::sig_runner[bitcast[argv, rawptr]];
        // std's default tool drivers (std/CMD/driver.sig), as their mains do
        if[r == 0] {
            return executor::run[];
        } elif[r == 1] {
            harness::begin[];
            harness::suites[];
            return harness::finish[];
        } elif[r == 2] {
            return source::run_args[];
        } elif[r == 3] {
            return runner::run[];
        } elif[r == 4] {
            return doc::run_args[];
        };
        expr k = sig::sig_sigld_args[argc, bitcast[argv, rawptr]];
        if[k >= 0] {
            run_sigld[argc - k, argv + k * 8];
        };
    };
    drv_set_inproc[inproc];
    cli_help_as_sig[];
    return fe_run[args::count[], args::argv_addr[]];
}
