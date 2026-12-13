/*
 * std/build/plan — the build graph as a program (libsig build, book 24.3).
 *
 * A build.sig is a program: `sigc --build` compiles it to a runner (cached
 * in .sigma-cache/build/), runs it, and executes the plan the runner writes
 * (incremental state, parallel steps, progress). This module is what the
 * runner calls to declare the graph:
 *
 *   use[std::build::plan];
 *   func main[] {
 *       expr boot = plan::target["bootloader"];
 *       boot.source["boot.sig"];  boot.freestanding[true];  boot.entry["boot"];
 *       expr k = plan::target["kernel"];
 *       k.source["kernel.sig"];   k.depends[boot];
 *       expr gen = plan::target["gen"];
 *       gen.run[plan::of[["cp", "a.txt", "out/a.txt"]], plan::of[["a.txt"]], plan::of[["out/a.txt"]]];
 *       plan::task["fmt", plan::of[["sigc", "run", "tools/fmt.sigs"]]];
 *       plan::emit[];
 *   }
 *
 * A task is a named command: `sigc NAME [args...]` runs it from the build
 * file's directory with the arguments appended, when the project has no
 * NAME.sigs or NAME.sig of its own. A build file may declare tasks only.
 *
 * Relative paths are relative to the build file's directory. Values are
 * checked when emit[] runs, with the build codes (D039 missing file,
 * D043 bad value, D044 unknown target, D045 cycle, D046 unsupported);
 * errors go to stderr and the runner exits 1.
 *
 * sigc passes the runner: --plan-out FILE --build-dir DIR --build-file PATH
 * --default-arch ARCH. Run by hand without them, emit[] prints the plan.
 */

mode[functional];

use[std::core::strings];
use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::collections::text];
use[std::fmt];
use[std::process::args];
use[std::process::cmd];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::dir];
use[std::platform::syscall::calls];

// ---- string lists -------------------------------------------------------------

store List {
    mut v: vector[str];

    op push[self: List, s: str] {
        match self.v.push[s] {
            Ok[n] => {},
            Err[e] => { panic["plan: out of memory"]; },
        };
    }

    op push_all[self: List, xs: noescape slice[str]] {
        over[i = 0 until xs.len] {
            self.push[xs[i]];
        };
    }

    op extend[self: List, other: List] {
        over[i = 0 until other.v.count[]] {
            self.push[other.v.get[i as i64]];
        };
    }

    op len[self: List] return[i64] {
        return self.v.count[];
    }

    op get[self: List, i: i64] return[str] {
        return self.v.get[i];
    }
}

func list[] return[List] {
    return List[v = vector_new[str][heap::default_allocator[]]];
}

func of[xs: noescape slice[str]] return[List] {
    mut l = list[];
    l.push_all[xs];
    return l;
}

// the parts joined into one string ("parts/" + name + ".txt")
func join[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["plan: out of memory"]; },
    };
    return "";
}

// a + b as a new list
func concat[a: List, b: List] return[List] {
    mut l = list[];
    l.extend[a];
    l.extend[b];
    return l;
}

// ---- the runner's context -------------------------------------------------------

mut G_init: bool   = false;
mut G_bdir: str    = "";
mut G_bfile: str   = "build.sig";
mut G_out: str     = "";
mut G_defarch: str = "";
mut G_errors: i64  = 0;

private func init[] {
    if[G_init] {
        return;
    };
    set G_init = true;
    mut i: i64 = 1;
    limit[i + 1 < args::count[]][i += 1] {
        expr a = args::get[i];
        if[strings::equal[a, "--plan-out"]] {
            set G_out = args::get[i + 1];
            set i += 1;
        } elif[strings::equal[a, "--build-dir"]] {
            set G_bdir = args::get[i + 1];
            set i += 1;
        } elif[strings::equal[a, "--build-file"]] {
            set G_bfile = args::get[i + 1];
            set i += 1;
        } elif[strings::equal[a, "--default-arch"]] {
            set G_defarch = args::get[i + 1];
            set i += 1;
        };
    };
    if[G_bdir.len == 0] {
        match dir::current_dir[] {
            Ok[d] => { set G_bdir = d; },
            Err[e] => { set G_bdir = "/"; },
        };
    };
    if[G_defarch.len == 0] {
        set G_defarch = "x86_64";
    };
}

// the build file's directory (absolute)
func build_dir[] return[str] {
    init[];
    return G_bdir;
}

private func cat[a: str, b: str] return[str] {
    match text::concat[a, b] {
        Ok[s] => { return s; },
        Err[e] => { panic["plan: out of memory"]; },
    };
    return "";
}

private func cat3[a: str, b: str, c: str] return[str] {
    return cat[cat[a, b], c];
}

// p with "." and ".." resolved, no double or trailing slash (path_norm)
func normalize[p: str] return[str] {
    mut parts  = list[];
    mut i: i64 = 0;
    expr n     = p.len as i64;
    expr abs   = n > 0 && p[0] as i64 == 47;
    limit[i < n] {
        limit[i < n && p[i] as i64 == 47][i += 1] {};
        if[i >= n] {
            break;
        };
        mut j = i;
        limit[j < n && p[j] as i64 != 47][j += 1] {};
        expr c = p[i until j];
        if[strings::equal[c, "."]] {
        } elif[strings::equal[c, ".."] && parts.len[] > 0] {
            parts.v.pop[];
        } else {
            parts.push[c];
        };
        set i = j;
    };
    mut b = text::builder_new[heap::default_allocator[]];
    if[abs] {
        b.append["/"];
    };
    over[k = 0 until parts.len[]] {
        if[k > 0] {
            b.append["/"];
        };
        b.append[parts.get[k as i64]];
    };
    match b.to_owned[] {
        Ok[s] => { return s; },
        Err[e] => { panic["plan: out of memory"]; },
    };
    return "";
}

// rel against the build directory (path_join)
func path[rel: str] return[str] {
    init[];
    if[rel.len > 0 && rel[0] as i64 == 47] {
        return normalize[rel];
    };
    return normalize[cat3[G_bdir, "/", rel]];
}

// report a build error (the runner exits 1 at emit[])
func error[code: str, msg: str] {
    cmd::write_err["error["];
    cmd::write_err[code];
    cmd::write_err["]: "];
    cmd::write_err[msg];
    cmd::write_err["\n"];
    set G_errors += 1;
}

// ---- the graph ------------------------------------------------------------------
//
// Flat tables keyed by target id; a property is (target, key, value).

mut G_names    = vector_new[str][heap::default_allocator[]];
mut G_linked   = vector_new[i64][heap::default_allocator[]];
mut G_implicit = vector_new[i64][heap::default_allocator[]];
mut G_pt       = vector_new[i64][heap::default_allocator[]]; // props
mut G_pk       = vector_new[str][heap::default_allocator[]];
mut G_pv       = vector_new[str][heap::default_allocator[]];
mut G_lt       = vector_new[i64][heap::default_allocator[]]; // list props: source, include, extern_c
mut G_lk       = vector_new[str][heap::default_allocator[]];
mut G_lv       = vector_new[str][heap::default_allocator[]];
mut G_dt       = vector_new[i64][heap::default_allocator[]]; // deps
mut G_dd       = vector_new[i64][heap::default_allocator[]];
mut G_st       = vector_new[i64][heap::default_allocator[]]; // steps: owner
mut G_at       = vector_new[i64][heap::default_allocator[]]; // step args: step, text, tool
mut G_av       = vector_new[str][heap::default_allocator[]];
mut G_atool    = vector_new[i64][heap::default_allocator[]];
mut G_io       = vector_new[i64][heap::default_allocator[]]; // step paths: step, kind, path
mut G_iok      = vector_new[i64][heap::default_allocator[]];
mut G_iov      = vector_new[str][heap::default_allocator[]];
mut G_ft       = vector_new[i64][heap::default_allocator[]]; // files[] rules
mut G_fv       = vector_new[str][heap::default_allocator[]];
mut G_xt       = vector_new[i64][heap::default_allocator[]]; // sections (-1: every target)
mut G_xn       = vector_new[str][heap::default_allocator[]];
mut G_xa       = vector_new[i64][heap::default_allocator[]];
mut G_partt    = vector_new[i64][heap::default_allocator[]]; // image parts given as targets
mut G_partk    = vector_new[str][heap::default_allocator[]];
mut G_partd    = vector_new[i64][heap::default_allocator[]];
mut G_tn       = vector_new[str][heap::default_allocator[]]; // tasks: name, command
mut G_tc       = vector_new[str][heap::default_allocator[]];

private func push_i[v: vector[i64], x: i64] {
    match v.push[x] {
        Ok[n] => {},
        Err[e] => { panic["plan: out of memory"]; },
    };
}

private func push_s[v: vector[str], x: str] {
    match v.push[x] {
        Ok[n] => {},
        Err[e] => { panic["plan: out of memory"]; },
    };
}

// the id of the target called name, or -1
func find[name: str] return[i64] {
    over[i = 0 until G_names.count[]] {
        if[strings::equal[G_names.get[i as i64], name]] {
            return i as i64;
        };
    };
    return 0 - 1;
}

private func new_target[name: str] return[i64] {
    expr id = G_names.count[];
    push_s[G_names, name];
    push_i[G_linked, 0];
    push_i[G_implicit, 0];
    return id;
}

private func prop_index[t: i64, key: str] return[i64] {
    over[i = 0 until G_pt.count[]] {
        if[G_pt.get[i as i64] == t && strings::equal[G_pk.get[i as i64], key]] {
            return i as i64;
        };
    };
    return 0 - 1;
}

// a property's value, "" when unset
func prop[t: i64, key: str] return[str] {
    expr i = prop_index[t, key];
    if[i < 0] {
        return "";
    };
    return G_pv.get[i];
}

func has_prop[t: i64, key: str] return[bool] {
    return prop_index[t, key] >= 0;
}

private func set_prop[t: i64, key: str, v: str] {
    expr i = prop_index[t, key];
    if[i >= 0] {
        G_pv.put[i, v];
        return;
    };
    push_i[G_pt, t];
    push_s[G_pk, key];
    push_s[G_pv, v];
}

private func add_list[t: i64, key: str, v: str] {
    push_i[G_lt, t];
    push_s[G_lk, key];
    push_s[G_lv, v];
}

// drop the property-set entries of a list ("=" replaces; the actions append)
private func clear_list[t: i64, key: str] {
    mut i: i64 = 0;
    limit[i < G_lt.count[]] {
        if[G_lt.get[i] == t && strings::equal[G_lk.get[i], key]] {
            G_lt.remove_at[i];
            G_lk.remove_at[i];
            G_lv.remove_at[i];
        } else {
            set i += 1;
        };
    };
}

private func add_dep[t: i64, d: i64] {
    push_i[G_dt, t];
    push_i[G_dd, d];
}

store Step {
    id: i64;

    op arg[self: Step, s: str] {
        push_i[G_at, self.id];
        push_s[G_av, s];
        push_i[G_atool, 0 - 1];
    }

    op args[self: Step, l: List] {
        over[i = 0 until l.len[]] {
            self.arg[l.get[i as i64]];
        };
    }

    // a program another target builds: its artifact path, and a dependency
    op tool[self: Step, t: Target] {
        push_i[G_at, self.id];
        push_s[G_av, ""];
        push_i[G_atool, t.id];
    }

    op input[self: Step, p: str] {
        push_i[G_io, self.id];
        push_i[G_iok, 0];
        push_s[G_iov, p];
    }

    op output[self: Step, p: str] {
        push_i[G_io, self.id];
        push_i[G_iok, 1];
        push_s[G_iov, p];
    }

    op inputs[self: Step, l: List] {
        over[i = 0 until l.len[]] {
            self.input[l.get[i as i64]];
        };
    }

    op outputs[self: Step, l: List] {
        over[i = 0 until l.len[]] {
            self.output[l.get[i as i64]];
        };
    }
}

store Target {
    id: i64;

    op name[self: Target] return[str] {
        return G_names.get[self.id];
    }

    // a property as set ("" when unset: defaults are applied at emit[])
    op value[self: Target, key: str] return[str] {
        return prop[self.id, key];
    }

    // source = "a.sig" (replaces earlier source values)
    op source[self: Target, p: str] {
        clear_list[self.id, "source"];
        add_list[self.id, "source", p];
        set_prop[self.id, "source", "1"];
    }

    op sources[self: Target, l: List] {
        clear_list[self.id, "source"];
        over[i = 0 until l.len[]] {
            add_list[self.id, "source", l.get[i as i64]];
        };
        set_prop[self.id, "source", "1"];
    }

    // compile["a.sig"]: one more source, after the source property's
    op compile[self: Target, p: str] {
        add_list[self.id, "compile", p];
    }

    op output[self: Target, p: str] { set_prop[self.id, "output", p]; }
    op arch[self: Target, a: str] { set_prop[self.id, "arch", a]; }
    op os[self: Target, o: str] { set_prop[self.id, "os", o]; }
    op mode[self: Target, m: str] { set_prop[self.id, "mode", m]; }
    op runtime[self: Target, r: str] { set_prop[self.id, "runtime", r]; }
    op entry[self: Target, e: str] { set_prop[self.id, "entry", e]; }
    op harness[self: Target, f: str] { set_prop[self.id, "harness", f]; }
    op linker_script[self: Target, p: str] { set_prop[self.id, "linker_script", p]; }
    op image[self: Target, p: str] { set_prop[self.id, "image", p]; }

    op freestanding[self: Target, on: bool] {
        if[on] { set_prop[self.id, "freestanding", "1"]; } else { set_prop[self.id, "freestanding", "0"]; };
    }

    op test[self: Target, on: bool] {
        if[on] { set_prop[self.id, "test", "1"]; } else { set_prop[self.id, "test", "0"]; };
    }

    // include = [...] / include["dir"]
    op include[self: Target, d: str] { add_list[self.id, "include", d]; }
    // extern_c = ["m", "libc"]
    op extern_c[self: Target, lib: str] { add_list[self.id, "extern_c", lib]; }
    // link[]: this target links (an entry point without main)
    op linked[self: Target] { G_linked.put[self.id, 1]; }

    /*
     * package["dir"]: a library package (sigc build --lib) in dir: libN.a,
     * iface/ and libN.manifest, N the target's name (package_name[...]).
     * The source is the library's root module or a directory of modules;
     * a target that depends on it is given --lib dir/libN.manifest.
     */
    op package[self: Target, dir: str] { set_prop[self.id, "package", dir]; }
    op package_name[self: Target, n: str] { set_prop[self.id, "package_name", n]; }

    // dynamic[true]: the package has libN.so too (sigc build --lib --dynamic)
    op dynamic[self: Target, on: bool] {
        if[on] { set_prop[self.id, "package_dynamic", "1"]; } else { set_prop[self.id, "package_dynamic", "0"]; };
    }
    // only["std."] / exclude["std.syntax."]: the canonical-name prefixes packaged
    op only[self: Target, prefix: str] { add_list[self.id, "pkg_only", prefix]; }
    op exclude[self: Target, prefix: str] { add_list[self.id, "pkg_exclude", prefix]; }

    op section[self: Target, sec: str, address: i64] {
        push_i[G_xt, self.id];
        push_s[G_xn, sec];
        push_i[G_xa, address];
    }

    // a boot image part given as a source file (an implicit freestanding target)
    op bootloader_src[self: Target, p: str] { set_prop[self.id, "bootloader", p]; }
    op kernel_src[self: Target, p: str] { set_prop[self.id, "kernel", p]; }
    // ... or as a target of its own
    op bootloader[self: Target, t: Target] {
        set_prop[self.id, "bootloader", ""];
        push_i[G_partt, self.id]; push_s[G_partk, "bootloader"]; push_i[G_partd, t.id];
    }
    op kernel[self: Target, t: Target] {
        set_prop[self.id, "kernel", ""];
        push_i[G_partt, self.id]; push_s[G_partk, "kernel"]; push_i[G_partd, t.id];
    }

    op depends[self: Target, d: Target] {
        set_prop[self.id, "depends", "1"];
        if[d.id == self.id] {
            error["D045", cat3["Build graph cycle: '", self.name[], "' depends on itself"]];
            return;
        };
        add_dep[self.id, d.id];
    }

    // a command step (run[cmd, inputs = ..., outputs = ...])
    op step[self: Target] return[Step] {
        expr id = G_st.count[];
        push_i[G_st, self.id];
        return Step[id = id];
    }

    // a step from its command; add its files on the result when it has any:
    //   t.command[plan::of[["true"]]];
    //   expr s = t.command[cmd];  s.inputs[srcs];  s.output["out/x"];
    op command[self: Target, cmd: List] return[Step] {
        expr s = self.step[];
        s.args[cmd];
        return s;
    }

    op run[self: Target, command: List, inputs: List, outputs: List] {
        expr s = self.step[];
        s.args[command];
        s.inputs[inputs];
        s.outputs[outputs];
    }

    // files["glob", key = value ...]: settings ("opt=O2") for matching sources
    op files[self: Target, pattern: str, settings: List] {
        self.files_at[pattern, settings, 0];
    }

    // the same, naming the build file line the rule came from (for D052)
    op files_at[self: Target, pattern: str, settings: List, line: i64] {
        init[];
        if[settings.len[] == 0] {
            error["D043", "files[...] needs a pattern and at least one setting: files[\"hot/*.sig\", opt = O2]"];
            return;
        };
        over[i = 0 until settings.len[]] {
            push_i[G_ft, self.id];
            push_s[
                G_fv,
                cat[cat3[path[pattern], "\t", settings.get[i as i64]], cat3["@", G_bfile, cat[":", int_text[line]]]],
            ];
        };
    }
}

// the target called name, declared now (D044 when it already exists)
func target[name: str] return[Target] {
    init[];
    if[find[name] >= 0] {
        error["D044", cat3["Duplicate build target '", name, "'"]];
        return Target[id = find[name]];
    };
    return Target[id = new_target[name]];
}

/*
 * a library package target: source (a root module or a directory of modules)
 * packaged in dir by sigc build --lib (Target.package):
 *   expr lib = plan::library["mylib", "src/mylib.sig", "build/lib/mylib"];
 *   app.depends[lib];
 */
func library[name: str, source: str, dir: str] return[Target] {
    expr t = target[name];
    t.source[source];
    t.package[dir];
    return t;
}

// a task: `sigc name [args...]` runs command with args appended, from the
// build file's directory
func task[name: str, command: List] {
    init[];
    over[i = 0 until G_tn.count[]] {
        if[strings::equal[G_tn.get[i as i64], name]] {
            error["D044", cat3["Duplicate build task '", name, "'"]];
            return;
        };
    };
    if[name.len == 0 || !ok_field[name]] {
        error["D043", "A build task needs a name without tabs or newlines"];
        return;
    };
    if[command.len[] == 0] {
        error["D043", cat3["The build task '", name, "' has no command"]];
        return;
    };
    mut c: str = "";
    over[i = 0 until command.len[]] {
        expr a = command.get[i as i64];
        if[!ok_field[a]] {
            return;
        };
        if[i > 0] {
            set c = cat[c, "\t"];
        };
        set c = cat[c, a];
    };
    push_s[G_tn, name];
    push_s[G_tc, c];
}

// a section placement for every target without its own layout (link { ... })
func section[sec: str, address: i64] {
    push_i[G_xt, 0 - 1];
    push_s[G_xn, sec];
    push_i[G_xa, address];
}

// ---- glob and lines --------------------------------------------------------------

private func wild[p: str, pi: i64, s: str, si: i64] return[bool] {
    if[pi >= p.len as i64] {
        return si >= s.len as i64;
    };
    if[p[pi] as i64 == 42] {
        mut k = si;
        limit[][k += 1] {
            if[wild[p, pi + 1, s, k]] {
                return true;
            };
            if[k >= s.len as i64] {
                return false;
            };
        };
    };
    if[si >= s.len as i64 || s[si] != p[pi]] {
        return false;
    };
    return wild[p, pi + 1, s, si + 1];
}

// pattern matches name (only * is special)
func wild_match[pattern: str, name: str] return[bool] {
    return wild[pattern, 0, name, 0];
}

// glob["dir/*.sig"]: the matching paths (as written: "dir/name"), sorted;
// only the last component may hold *
func glob[pattern: str] return[List] {
    init[];
    mut out     = list[];
    mut sl: i64 = 0 - 1;
    over[i = 0 until pattern.len] {
        if[pattern[i] as i64 == 47] {
            set sl = i as i64;
        };
    };
    over[i = 0 until sl] {
        if[pattern[i] as i64 == 42] {
            error["D043", "Only the last component of a glob pattern may hold *"];
            return out;
        };
    };
    expr prefix = pattern[0 until sl + 1];
    expr npat   = pattern[sl + 1 until pattern.len];
    mut full    = G_bdir;
    if[sl >= 0] {
        set full = path[prefix];
    };
    mut ds = dir::stream_of_fd[0 - 1];
    match dir::open_stream[full] {
        Ok[s] => { set ds = s; },
        Err[e] => {
            error["D039", cat["glob directory not found: ", full]];
            return out;
        },
    };
    mut names = list[];
    limit[ds.next[]] {
        if[ds.is_dot[]] {
            continue;
        };
        mut nm: str = "";
        @unsafe {
            set nm = view[bitcast[bitcast[addr[ds.buf[0]], i64] + ds.cur + 19, ptr[u8]], ds.name_len[]] as str;
        };
        if[nm[0] as i64 == 46 && !(npat.len > 0 && npat[0] as i64 == 46)] {
            continue;
        };
        if[wild_match[npat, nm]] {
            names.push[cat[nm, ""]];
        };
    };
    ds.close[];
    // insertion sort, byte order
    expr cnt   = names.len[];
    mut i: i64 = 1;
    limit[i < cnt][i += 1] {
        expr x = names.get[i];
        mut j  = i;
        limit[j > 0 && strings::compare[x, names.get[j - 1]] < 0][j -= 1] {
            names.v.put[j, names.get[j - 1]];
        };
        names.v.put[j, x];
    };
    over[k = 0 until cnt] {
        out.push[cat[prefix, names.get[k as i64]]];
    };
    return out;
}

// lines["file"]: its lines, trimmed, without empty lines and # comments
func lines[rel: str] return[List] {
    init[];
    mut out   = list[];
    expr full = path[rel];
    match file::load[full] {
        Ok[s] => {
            mut i: i64 = 0;
            expr n     = s.len as i64;
            limit[i < n] {
                mut j = i;
                limit[j < n && s[j] as i64 != 10][j += 1] {};
                expr ln = strings::trim[s[i until j]];
                if[ln.len > 0 && ln[0] as i64 != 35] {
                    out.push[ln];
                };
                set i = j + 1;
            };
        },
        Err[e] => {
            error["D039", cat["Build file list not found: ", full]];
        },
    };
    return out;
}

// ---- the plan ---------------------------------------------------------------------

// v in decimal / in lower-case hex (std::fmt), for plan fields
func int_text[v: i64] return[str] {
    match fmt::to_text[v] {
        Ok[t] => { return t; },
        Err[e] => { panic["plan: out of memory"]; },
    };
    return "";
}

private func hex_text[v: i64] return[str] {
    match fmt::format_text["{:x}", [v]] {
        Ok[t] => { return t; },
        Err[e] => { panic["plan: out of memory"]; },
    };
    return "";
}

mut G_plan  = text::builder_new[heap::default_allocator[]];
mut G_level = vector_new[i64][heap::default_allocator[]];
mut G_visit = vector_new[i64][heap::default_allocator[]];

private func pl[s: str] {
    G_plan.append[s];
}

private func ok_field[v: str] return[bool] {
    over[i = 0 until v.len] {
        if[v[i] as i64 == 9 || v[i] as i64 == 10] {
            error["D043", "A build path or name cannot contain a tab or a newline"];
            return false;
        };
    };
    return true;
}

private func line[key: str, v: str] {
    if[!ok_field[v]] {
        return;
    };
    pl[key];
    pl["\t"];
    pl[v];
    pl["\n"];
}

private func has_steps[t: i64] return[bool] {
    over[i = 0 until G_st.count[]] {
        if[G_st.get[i as i64] == t] {
            return true;
        };
    };
    return false;
}

private func list_count[t: i64, key: str] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until G_lt.count[]] {
        if[G_lt.get[i as i64] == t && strings::equal[G_lk.get[i as i64], key]] {
            set n += 1;
        };
    };
    return n;
}

private func arch_plan[a: str] return[str] {
    if[strings::equal[a, "x86_64"]] { return "amd64"; };
    if[strings::equal[a, "aarch64"] || strings::equal[a, "arm64"]] { return "arm64"; };
    if[strings::equal[a, "riscv64"]] { return "rv64"; };
    return "";
}

private func bad_value[key: str, want: str, got: str] {
    error[
        "D043",
        cat[cat3["Invalid value for build property '", key, "': expected "], cat3[want, ", found '", cat[got, "'"]]],
    ];
}

// the artifact path of a target: output, else its name
func artifact[t: i64] return[str] {
    if[has_prop[t, "package"]] {
        return cat[path[prop[t, "package"]], cat3["/lib", package_name_of[t], ".manifest"]];
    };
    if[has_prop[t, "output"]] {
        return path[prop[t, "output"]];
    };
    return path[G_names.get[t]];
}

// a package's N (libN.a): package_name, else the target's name
func package_name_of[t: i64] return[str] {
    if[has_prop[t, "package_name"]] {
        return prop[t, "package_name"];
    };
    return G_names.get[t];
}

// image parts given as sources become targets of their own (target_check)
private func check_target[t: i64] {
    expr img = has_prop[t, "image"];
    expr bl  = has_prop[t, "bootloader"];
    expr kr  = has_prop[t, "kernel"];
    if[img] {
        if[has_prop[t, "source"] || list_count[t, "compile"] > 0] {
            error["D043", "A boot image target is made of bootloader and kernel, not source"];
        };
        if[!bl && !kr] {
            error["D043", "A boot image needs a bootloader or a kernel"];
        };
        expr keys: array[str, 2] = ["bootloader", "kernel"];
        over[k = 0 until 2] {
            expr key = keys[k];
            if[!has_prop[t, key]] {
                continue;
            };
            mut part: i64 = 0 - 1;
            over[i = 0 until G_partt.count[]] {
                if[G_partt.get[i as i64] == t && strings::equal[G_partk.get[i as i64], key]] {
                    set part = G_partd.get[i as i64];
                };
            };
            if[part < 0] {
                set part = new_target[cat3[G_names.get[t], ".", key]];
                G_implicit.put[part, 1];
                add_list[part, "source", prop[t, key]];
                set_prop[part, "source", "1"];
                set_prop[part, "freestanding", "1"];
                expr inherit: array[str, 3] = ["arch", "os", "mode"];
                over[j = 0 until 3] {
                    if[has_prop[t, inherit[j]]] {
                        set_prop[part, inherit[j], prop[t, inherit[j]]];
                    };
                };
            };
            push_i[G_partt, t]; push_s[G_partk, "@part"]; push_i[G_partd, part];
            add_dep[t, part];
        };
    } elif[bl || kr] {
        error["D043", "bootloader and kernel are the parts of a boot image: set image = \"file\" as well"];
    };
    if[has_steps[t]] {
        expr keys2: array[str, 14] = [
            "source",
            "output",
            "arch",
            "os",
            "mode",
            "freestanding",
            "runtime",
            "linker_script",
            "entry",
            "test",
            "harness",
            "image",
            "bootloader",
            "kernel",
        ];
        over[k = 0 until 14] {
            if[has_prop[t, keys2[k]]] {
                error[
                    "D043",
                    cat3[
                        "'",
                        keys2[k],
                        "' does not apply to a command target (one that runs run[...] steps): it takes only depends",
                    ],
                ];
            };
        };
        if[list_count[t, "compile"] > 0 || list_count[t, "include"] > 0 || G_linked.get[t] == 1] {
            error["D043", "A command target runs steps: compile[...], include[...] and link[] do not apply to it"];
        };
        over[i = 0 until G_at.count[]] {
            expr d = G_atool.get[i as i64];
            if[d >= 0 && G_st.get[G_at.get[i as i64]] == t] {
                if[d == t] {
                    error["D045", cat3["Build graph cycle: '", G_names.get[t], "' runs itself"]];
                } elif[has_steps[d] || has_prop[d, "image"]] {
                    error[
                        "D043",
                        cat3["'", G_names.get[d], "' is not a program: a command can run a target that compiles one"],
                    ];
                } else {
                    add_dep[t, d];
                };
            };
        };
    };
}

private func emit_deps[t: i64] {
    over[i = 0 until G_dt.count[]] {
        if[G_dt.get[i as i64] == t] {
            line["dep", G_names.get[G_dd.get[i as i64]]];
        };
    };
}

private func emit_steps[t: i64] {
    line["kind", "command"];
    mut k: i64 = 0;
    over[s = 0 until G_st.count[]] {
        if[G_st.get[s as i64] != t] {
            continue;
        };
        pl["step\t"];
        pl[int_text[k]];
        pl["\n"];
        set k += 1;
        over[i = 0 until G_at.count[]] {
            if[G_at.get[i as i64] == s as i64] {
                expr d = G_atool.get[i as i64];
                if[d >= 0] {
                    line["tool", G_names.get[d]];
                    line["arg", artifact[d]];
                } else {
                    line["arg", G_av.get[i as i64]];
                };
            };
        };
        over[kind = 0 until 2] {
            over[i = 0 until G_io.count[]] {
                if[G_io.get[i as i64] == s as i64 && G_iok.get[i as i64] == kind as i64] {
                    if[kind == 0] {
                        line["input", path[G_iov.get[i as i64]]];
                    } else {
                        line["output", path[G_iov.get[i as i64]]];
                    };
                };
            };
        };
    };
    emit_deps[t];
    pl["end\n"];
}

private func source_checked[rel: str] return[str] {
    expr full = path[rel];
    if[!stat::exists[full]] {
        error["D039", cat[cat3["Build source not found: ", rel, " (looked for "], cat[full, ")"]]];
    };
    return full;
}

private func emit_target[t: i64] {
    expr name = G_names.get[t];
    pl["target\t"];
    pl[name];
    pl["\t"];
    pl[int_text[G_level.get[t]]];
    pl["\n"];
    if[has_steps[t]] {
        emit_steps[t];
        return;
    };
    mut arch: str = G_defarch;
    if[has_prop[t, "arch"]] {
        set arch = prop[t, "arch"];
    };
    expr an = arch_plan[arch];
    if[an.len == 0] {
        bad_value["arch", "x86_64, aarch64 (arm64) or riscv64", arch];
    } else {
        line["arch", an];
    };
    mut os: str = "linux";
    if[has_prop[t, "os"]] {
        set os = prop[t, "os"];
    };
    if[strings::equal[os, "darwin"] || strings::equal[os, "windows"]] {
        error["D046", cat3["os = ", os, " is not supported yet: sigil emits ELF for linux and baremetal targets"]];
    } elif[!strings::equal[os, "linux"] && !strings::equal[os, "baremetal"]] {
        bad_value["os", "linux, darwin, windows or baremetal", os];
    } else {
        line["os", os];
    };
    mut md: str = "debug";
    if[has_prop[t, "mode"]] {
        set md = prop[t, "mode"];
    };
    if[!strings::equal[md, "debug"] && !strings::equal[md, "release"] && !strings::equal[md, "size"] && !strings::equal[md, "profile"]] {
        bad_value["mode", "debug, release, size or profile", md];
    } else {
        line["mode", md];
    };
    mut fs: bool = strings::equal[os, "baremetal"];
    if[has_prop[t, "freestanding"]] {
        set fs = strings::equal[prop[t, "freestanding"], "1"];
    };
    if[fs] { line["freestanding", "1"]; } else { line["freestanding", "0"]; };
    mut rt: str = "sigma";
    if[has_prop[t, "runtime"]] {
        set rt = prop[t, "runtime"];
    };
    if[strings::equal[rt, "none"]] {
        line["runtime", "none"];
    } elif[strings::equal[rt, "sigma"] || strings::equal[rt, "default"]] {
        line["runtime", "sigma"];
    } else {
        bad_value["runtime", "none or sigma", rt];
    };
    if[G_linked.get[t] == 1] {
        line["link", "1"];
    };
    if[has_prop[t, "entry"] && prop[t, "entry"].len > 0] {
        line["entry", prop[t, "entry"]];
    };
    mut istest: bool = strings::equal[prop[t, "test"], "1"];
    if[has_prop[t, "harness"]] {
        if[prop[t, "harness"].len == 0] {
            bad_value["harness", "the name of a function: harness = run_tests", ""];
        } else {
            line["harness", prop[t, "harness"]];
            set istest = false;
        };
    };
    if[istest] {
        line["test", "1"];
    };
    // sources: the source property, then compile[...]
    expr nsrc = list_count[t, "source"] + list_count[t, "compile"];
    if[nsrc == 0 && !has_prop[t, "image"]] {
        error["D043", cat3["Build target '", name, "' has no source (set source = ... or call compile[...])"]];
    };
    expr srckeys: array[str, 2] = ["source", "compile"];
    over[k = 0 until 2] {
        over[i = 0 until G_lt.count[]] {
            if[G_lt.get[i as i64] == t && strings::equal[G_lk.get[i as i64], srckeys[k]]] {
                line["src", source_checked[G_lv.get[i as i64]]];
            };
        };
    };
    line["out", artifact[t]];
    if[has_prop[t, "package"]] {
        line["package", path[prop[t, "package"]]];
        line["package_name", package_name_of[t]];
        if[strings::equal[prop[t, "package_dynamic"], "1"]] {
            line["package_dynamic", "1"];
        };
        expr pkeys: array[str, 2] = ["pkg_only", "pkg_exclude"];
        over[k = 0 until 2] {
            over[i = 0 until G_lt.count[]] {
                if[G_lt.get[i as i64] == t && strings::equal[G_lk.get[i as i64], pkeys[k]]] {
                    line[pkeys[k], G_lv.get[i as i64]];
                };
            };
        };
    };
    if[has_prop[t, "image"]] {
        line["image", path[prop[t, "image"]]];
    };
    over[i = 0 until G_partt.count[]] {
        if[G_partt.get[i as i64] == t && strings::equal[G_partk.get[i as i64], "@part"]] {
            line["part", G_names.get[G_partd.get[i as i64]]];
        };
    };
    over[i = 0 until G_lt.count[]] {
        if[G_lt.get[i as i64] == t && strings::equal[G_lk.get[i as i64], "include"]] {
            expr idir = path[G_lv.get[i as i64]];
            if[!stat::is_dir[idir]] {
                error["D039", cat["Build include directory not found: ", idir]];
            } else {
                line["incdir", idir];
            };
        };
    };
    over[i = 0 until G_ft.count[]] {
        if[G_ft.get[i as i64] == t] {
            // GLOB<tab>key=value@FILE:LINE: the tab is the format's own
            pl["filecfg\t"];
            pl[G_fv.get[i as i64]];
            pl["\n"];
        };
    };
    if[list_count[t, "extern_c"] > 0 && fs] {
        error["D046", "A freestanding target links no C library: drop extern_c or freestanding"];
    };
    over[i = 0 until G_lt.count[]] {
        if[G_lt.get[i as i64] == t && strings::equal[G_lk.get[i as i64], "extern_c"]] {
            mut ln = G_lv.get[i as i64];
            if[strings::equal[ln, "libc"] || strings::equal[ln, "c"]] {
                line["libc", "1"];
            } else {
                if[ln.len > 3 && strings::starts_with[ln, "lib"]] {
                    set ln = ln[3 until ln.len];
                };
                line["lib", ln];
            };
        };
    };
    expr has_script = has_prop[t, "linker_script"];
    if[has_script] {
        line["script", source_checked[prop[t, "linker_script"]]];
    };
    mut own_secs: bool = false;
    over[i = 0 until G_xt.count[]] {
        if[G_xt.get[i as i64] == t] {
            set own_secs = true;
        };
    };
    mut want: i64 = t;
    if[!own_secs && !has_script] {
        set want = 0 - 1;
    };
    if[own_secs || !has_script] {
        over[i = 0 until G_xt.count[]] {
            if[G_xt.get[i as i64] == want && ok_field[G_xn.get[i as i64]]] {
                pl["section\t"];
                pl[G_xn.get[i as i64]];
                pl["\t0x"];
                pl[hex_text[G_xa.get[i as i64]]];
                pl["\n"];
            };
        };
    };
    emit_deps[t];
    pl["end\n"];
}

// every target after its dependencies; D045 on a cycle
private func visit[t: i64, stack: vector[i64]] return[i64] {
    if[G_visit.get[t] == 2] {
        return G_level.get[t];
    };
    if[G_visit.get[t] == 1] {
        mut b = text::builder_new[heap::default_allocator[]];
        b.append["Build graph cycle: "];
        mut on: bool = false;
        over[i = 0 until stack.count[]] {
            expr s = stack.get[i as i64];
            if[s == t] {
                set on = true;
            };
            if[on] {
                b.append[G_names.get[s]];
                b.append[" -> "];
            };
        };
        b.append[G_names.get[t]];
        match b.to_owned[] {
            Ok[m] => { error["D045", m]; },
            Err[e] => { error["D045", "Build graph cycle"]; },
        };
        return 0 - 1;
    };
    G_visit.put[t, 1];
    push_i[stack, t];
    mut lvl: i64 = 1;
    over[i = 0 until G_dt.count[]] {
        if[G_dt.get[i as i64] == t] {
            expr dl = visit[G_dd.get[i as i64], stack];
            if[dl < 0] {
                return 0 - 1;
            };
            if[dl + 1 > lvl] {
                set lvl = dl + 1;
            };
        };
    };
    stack.pop[];
    G_visit.put[t, 2];
    G_level.put[t, lvl];
    emit_target[t];
    return lvl;
}

// the plan as text (after the checks); "" when there were errors
func render[] return[str] {
    init[];
    expr n0 = G_names.count[];
    if[n0 == 0 && G_tn.count[] == 0] {
        error["D043", "The build file declares no build target"];
    };
    over[i = 0 until n0] {
        check_target[i as i64];
    };
    if[G_errors > 0] {
        return "";
    };
    over[i = 0 until G_names.count[]] {
        push_i[G_level, 0];
        push_i[G_visit, 0];
    };
    G_plan.clear[];
    pl["plan\t1\n"];
    // tasks first: a line after a target would belong to it
    over[i = 0 until G_tn.count[]] {
        pl["task\t"];
        pl[G_tn.get[i as i64]];
        pl["\t"];
        pl[G_tc.get[i as i64]];
        pl["\n"];
    };
    mut stack = vector_new[i64][heap::default_allocator[]];
    over[i = 0 until G_names.count[]] {
        if[visit[i as i64, stack] < 0] {
            return "";
        };
    };
    if[G_errors > 0] {
        return "";
    };
    match G_plan.to_owned[] {
        Ok[s] => { return s; },
        Err[e] => { return ""; },
    };
    return "";
}

// write the plan where sigc asked for it (stdout when run by hand) and exit:
// 0 when the graph is sound, 1 after any error
func emit[] {
    expr s        = render[];
    mut code: i64 = 0;
    if[G_errors > 0] {
        set code = 1;
    } elif[G_out.len > 0] {
        match file::create[G_out] {
            Ok[fd] => {
                match file::write_all[fd, s] {
                    Ok[n] => {},
                    Err[e] => { set code = 1; },
                };
                file::close[fd];
            },
            Err[e] => {
                cmd::write_err["plan: cannot write "];
                cmd::write_err[G_out];
                cmd::write_err["\n"];
                set code = 1;
            },
        };
    } else {
        @unsafe {
            calls::sys_write[1, bitcast[s.data, i64], s.len as i64];
        };
    };
    calls::sys_exit_group[code];
}
