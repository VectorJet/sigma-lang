/*
 * features/build/project — what is left of the project layer once build
 * files became programs (book 18.6, 24.3): a module's SIGMA.toml mode, and
 * the default architecture a build program's targets get (SIGMA.toml's
 * target, else the host). The build graph itself is std::build::plan,
 * built by the build program (runner.sig); schedule.sig executes its plan.
 */

use[NODE_SIZE from defs];
use[N_MODE from syntax];
use[cstr_addr, cstr_at, cstr_eq, cstr_len, fe_alloc from rt];
use[node_a, node_kind, node_next, node_set_a, node_set_b, node_set_next, node_set_src, node_src from node];
use[module_toml, path_abs, path_dir, toml_find_up, toml_mode, toml_target from sigma::compiler::driver::toml];

mut G_host: i64    = 0;
mut G_bdir: i64    = 0;
mut G_defarch: i64 = 0;

// a module without its own mode[...] takes the global mode of its root
export func project_apply_mode[prog: i64, path: i64] {
    @unsafe {
        expr t = module_toml[path];
        if[t == 0] {
            return;
        };
        expr m: cstr = cstr_at[toml_mode[t]];
        if[m == null] {
            return;
        };
        mut it: i64 = node_a[prog];
        limit[it != 0] {
            if[node_kind[it] == N_MODE] {
                return;
            };
            set it = node_next[it];
        };
        expr n                             = fe_alloc[NODE_SIZE];
        set deref[bitcast[n, rawptr], i64] = N_MODE;
        node_set_src[n, node_src[prog]];
        node_set_a[n, m];
        node_set_b[n, cstr_at[cstr_len[m]]];
        node_set_next[n, node_a[prog]];
        node_set_a[prog, cstr_at[n]];
    };
}

// the build file's context: its directory (for SIGMA.toml) and the host
export func build_env_init[path: i64, host: i64] {
    set G_host = cstr_addr["x86_64"];
    if[host != 0] {
        set G_host = host;
    };
    set G_bdir    = cstr_addr[path_dir[cstr_addr[path_abs[cstr_at[path]]]]];
    set G_defarch = 0;
}

// the default architecture: SIGMA.toml's target, else the host (24.4)
export func default_arch[] return[cstr] {
    if[G_defarch == 0] {
        set G_defarch = G_host;
        expr t        = toml_find_up[G_bdir];
        if[t != 0] {
            expr tg = toml_target[t];
            if[tg != 0] {
                if[cstr_eq[tg, "amd64"] == 1] {
                    set G_defarch = cstr_addr["x86_64"];
                } elif[cstr_eq[tg, "arm64"] == 1] {
                    set G_defarch = cstr_addr["aarch64"];
                } else {
                    set G_defarch = cstr_addr["riscv64"];
                };
            };
        };
    };
    return cstr_at[G_defarch];
}
