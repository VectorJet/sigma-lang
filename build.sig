/*
 * build.sig — Sigma's own build program (book 24.3): the compiler, the
 * standard library and the examples, for every target sigil supports.
 * sigc --build compiles this file against std::build::plan, runs it, and
 * executes the plan it emits:
 *
 *     build/sigc --build
 *     build/sigc --build sigc       (or: make) the compiler only
 *     build/sigc --build hello_aarch64 --force
 *
 * build/sigil and the bootstrap compiler are C and seed-dialect code, built
 * by the Makefile (bootstrap/legacy/build.sh). Artifacts go to build/sigma/<arch>/;
 * the cache is .sigma-cache/.
 *
 * The compiler (book 32.4) is built in two stages. Stage 0 is the frozen
 * minimum-host compiler, bootstrap/frozen/production, which is Sigma in
 * the seed's dialect: feprep gives each module the externs it calls and
 * defs.sig's constants, the bootstrap compiler compiles it, the bootstrap's
 * peephole trims it, and the modules link into build/sigc0. Stage 1 is
 * sigma/compiler (MODULES lists its files), compiled by stage 0 into
 * build/sigc. tools/compiler-tools/sigc0.sh does the same in sh, for a tree
 * with no build/sigc yet.
 */

use[std::build::plan];

expr peephole = "bootstrap/legacy/build/tools/peephole";
expr fe       = "build/fe/";
expr out_dir  = "build/sigma/";

// the bootstrap compiler, which reports success on stdout: quiet
func boot_compile[t: plan::Target, src: str, dst: str] {
    t.run[
        plan::of[[
            "sh",
            "-c",
            "exec \"$0\" \"$@\" > /dev/null",
            "bootstrap/legacy/build/sigc",
            src,
            "-o",
            dst,
            "--object",
        ]],
        plan::of[[src, "bootstrap/legacy/build/sigc"]],
        plan::of[[dst]],
    ];
}

// a seed-dialect file -> stem.raw.o: compile, trim, assemble
func seed_object[t: plan::Target, src: str, stem: str] {
    expr s    = plan::join[[stem, ".s"]];
    expr opt  = plan::join[[stem, ".opt.s"]];
    expr rawo = plan::join[[stem, ".raw.o"]];
    boot_compile[t, src, s];
    t.run[plan::of[[peephole, s, opt]], plan::of[[s]], plan::of[[opt]]];
    t.run[plan::of[["nasm", "-f", "elf64", "-O1", opt, "-o", rawo]], plan::of[[opt]], plan::of[[rawo]]];
}

// one frontend module: its object keeps only its own functions global
func fe_module[t: plan::Target, m: str] {
    expr stem = plan::join[[fe, m]];
    seed_object[t, plan::join[[stem, ".sig"]], stem];
    expr rawo = plan::join[[stem, ".raw.o"]];
    expr keep = plan::join[[stem, ".keep"]];
    expr obj  = plan::join[[stem, ".o"]];
    t.run[
        plan::of[[
            "sh",
            "tools/compiler-tools/x86.sh",
            "objcopy",
            plan::join[["--keep-global-symbols=", keep]],
            rawo,
            obj,
        ]],
        plan::of[[rawo, keep]],
        plan::of[[obj]],
    ];
}

expr STD_COUNT: i64 = 156;
expr std_sources: array[str, 165] = [
    "sigma/lib/std/alloc/allocator.sig",
    "sigma/lib/std/alloc/arena.sig",
    "sigma/lib/std/alloc/fixed.sig",
    "sigma/lib/std/alloc/general.sig",
    "sigma/lib/std/alloc/heap.sig",
    "sigma/lib/std/alloc/page.sig",
    "sigma/lib/std/alloc/pool.sig",
    "sigma/lib/std/alloc/slab.sig",
    "sigma/lib/std/collections/block.sig",
    "sigma/lib/std/collections/hashmap.sig",
    "sigma/lib/std/collections/hashset.sig",
    "sigma/lib/std/collections/queue.sig",
    "sigma/lib/std/collections/ring.sig",
    "sigma/lib/std/collections/stack.sig",
    "sigma/lib/std/collections/stringmap.sig",
    "sigma/lib/std/collections/text.sig",
    "sigma/lib/std/collections/tree.sig",
    "sigma/lib/std/collections/vector.sig",
    "sigma/lib/std/crypto/aead.sig",
    "sigma/lib/std/crypto/aes.sig",
    "sigma/lib/std/crypto/argon2.sig",
    "sigma/lib/std/crypto/base64.sig",
    "sigma/lib/std/crypto/bits.sig",
    "sigma/lib/std/crypto/blake2.sig",
    "sigma/lib/std/crypto/blake3.sig",
    "sigma/lib/std/crypto/chacha20.sig",
    "sigma/lib/std/crypto/ct.sig",
    "sigma/lib/std/crypto/der.sig",
    "sigma/lib/std/crypto/ecdh.sig",
    "sigma/lib/std/crypto/ecdsa.sig",
    "sigma/lib/std/crypto/ed25519.sig",
    "sigma/lib/std/crypto/encoding.sig",
    "sigma/lib/std/crypto/error.sig",
    "sigma/lib/std/crypto/gcm.sig",
    "sigma/lib/std/crypto/hash.sig",
    "sigma/lib/std/crypto/hex.sig",
    "sigma/lib/std/crypto/hkdf.sig",
    "sigma/lib/std/crypto/hmac.sig",
    "sigma/lib/std/crypto/key.sig",
    "sigma/lib/std/crypto/kmac.sig",
    "sigma/lib/std/crypto/md5.sig",
    "sigma/lib/std/crypto/nonce.sig",
    "sigma/lib/std/crypto/password.sig",
    "sigma/lib/std/crypto/pbkdf2.sig",
    "sigma/lib/std/crypto/pem.sig",
    "sigma/lib/std/crypto/p384.sig",
    "sigma/lib/std/crypto/poly1305.sig",
    "sigma/lib/std/crypto/random.sig",
    "sigma/lib/std/crypto/rsa.sig",
    "sigma/lib/std/crypto/salt.sig",
    "sigma/lib/std/crypto/scrypt.sig",
    "sigma/lib/std/crypto/secure.sig",
    "sigma/lib/std/crypto/sha1.sig",
    "sigma/lib/std/crypto/sha2.sig",
    "sigma/lib/std/crypto/sha3.sig",
    "sigma/lib/std/crypto/shake.sig",
    "sigma/lib/std/crypto/x25519.sig",
    "sigma/lib/std/crypto/x509/asn1.sig",
    "sigma/lib/std/crypto/x509/constraints.sig",
    "sigma/lib/std/crypto/x509/crl.sig",
    "sigma/lib/std/crypto/x509/ct.sig",
    "sigma/lib/std/crypto/x509/names.sig",
    "sigma/lib/std/crypto/x509/ocsp.sig",
    "sigma/lib/std/crypto/x509/parse.sig",
    "sigma/lib/std/crypto/x509/path.sig",
    "sigma/lib/std/crypto/x509/policy.sig",
    "sigma/lib/std/crypto/x509/signature.sig",
    "sigma/lib/std/crypto/x509/time.sig",
    "sigma/lib/std/crypto/x509/types.sig",
    "sigma/lib/std/crypto/tls13.sig",
    "sigma/lib/std/core/bytes.sig",
    "sigma/lib/std/core/endian.sig",
    "sigma/lib/std/core/errors.sig",
    "sigma/lib/std/core/floatconv.sig",
    "sigma/lib/std/core/integers.sig",
    "sigma/lib/std/core/math.sig",
    "sigma/lib/std/core/memory.sig",
    "sigma/lib/std/core/option.sig",
    "sigma/lib/std/core/order.sig",
    "sigma/lib/std/core/result.sig",
    "sigma/lib/std/core/slices.sig",
    "sigma/lib/std/core/strings.sig",
    "sigma/lib/std/core/types.sig",
    "sigma/lib/std/encoding/csv.sig",
    "sigma/lib/std/encoding/document.sig",
    "sigma/lib/std/encoding/ini.sig",
    "sigma/lib/std/encoding/json.sig",
    "sigma/lib/std/encoding/jsonschema.sig",
    "sigma/lib/std/encoding/typed.sig",
    "sigma/lib/std/encoding/toml.sig",
    "sigma/lib/std/encoding/xml.sig",
    "sigma/lib/std/encoding/yaml.sig",
    "sigma/lib/std/fs.sig",
    "sigma/lib/std/fs/dir.sig",
    "sigma/lib/std/fs/error.sig",
    "sigma/lib/std/fs/file.sig",
    "sigma/lib/std/fs/link.sig",
    "sigma/lib/std/fs/path.sig",
    "sigma/lib/std/fs/stat.sig",
    "sigma/lib/std/fs/stream.sig",
    "sigma/lib/std/io.sig",
    "sigma/lib/std/io/buffered.sig",
    "sigma/lib/std/io/fd.sig",
    "sigma/lib/std/io/format.sig",
    "sigma/lib/std/io/hold.sig",
    "sigma/lib/std/io/print.sig",
    "sigma/lib/std/io/reader.sig",
    "sigma/lib/std/io/stdio.sig",
    "sigma/lib/std/io/terminal.sig",
    "sigma/lib/std/io/writer.sig",
    "sigma/lib/std/net.sig",
    "sigma/lib/std/net/address.sig",
    "sigma/lib/std/net/resolve.sig",
    "sigma/lib/std/net/socket.sig",
    "sigma/lib/std/net/tcp.sig",
    "sigma/lib/std/net/tls.sig",
    "sigma/lib/std/net/udp.sig",
    "sigma/lib/std/platform/atomic/ops.sig",
    "sigma/lib/std/platform/ffi/c_abi.sig",
    "sigma/lib/std/platform/ffi/libdl.sig",
    "sigma/lib/std/platform/linux/amd64/abi.sig",
    "sigma/lib/std/platform/linux/amd64/syscalls.sig",
    "sigma/lib/std/platform/linux/arch.sig",
    "sigma/lib/std/platform/linux/arm64/abi.sig",
    "sigma/lib/std/platform/linux/arm64/syscalls.sig",
    "sigma/lib/std/platform/linux/auxv.sig",
    "sigma/lib/std/platform/linux/clone.sig",
    "sigma/lib/std/platform/linux/consts.sig",
    "sigma/lib/std/platform/linux/kstat.sig",
    "sigma/lib/std/platform/linux/rv64/abi.sig",
    "sigma/lib/std/platform/linux/rv64/syscalls.sig",
    "sigma/lib/std/platform/linux/select.sig",
    "sigma/lib/std/platform/linux/signal.sig",
    "sigma/lib/std/platform/syscall/calls.sig",
    "sigma/lib/std/platform/syscall/errno.sig",
    "sigma/lib/std/platform/syscall/posix.sig",
    "sigma/lib/std/platform/syscall/syscall.sig",
    "sigma/lib/std/platform/virtual_memory/mapping.sig",
    "sigma/lib/std/platform/virtual_memory/region.sig",
    "sigma/lib/std/process/args.sig",
    "sigma/lib/std/process/env.sig",
    "sigma/lib/std/process/cmd.sig",
    "sigma/lib/std/process/child.sig",
    "sigma/lib/std/process/proc.sig",
    "sigma/lib/std/process/chain.sig",
    "sigma/lib/std/build/stale.sig",
    "sigma/lib/std/build/walk.sig",
    "sigma/lib/std/build/log.sig",
    "sigma/lib/std/build/rebuild.sig",
    "sigma/lib/std/build/plan.sig",
    "sigma/lib/std/sync/atomic.sig",
    "sigma/lib/std/sync/channel.sig",
    "sigma/lib/std/sync/mailbox.sig",
    "sigma/lib/std/sync/mutex.sig",
    "sigma/lib/std/sync/rwlock.sig",
    "sigma/lib/std/sync/semaphore.sig",
    "sigma/lib/std/sync/shared.sig",
    "sigma/lib/std/sync/thread.sig",
    "sigma/lib/std/text/idna.sig",
    "sigma/lib/std/text/idna_tables.sig",
    "sigma/lib/std/text/fuzzy.sig",
    "sigma/lib/std/text/patch.sig",
    "sigma/lib/std/thread.sig",
    "sigma/lib/std/time.sig",
    "sigma/lib/std/time/clock.sig",
];

func std_for[a: str, sigc: plan::Target] return[plan::Target] {
    expr t = plan::target[plan::join[["std_", a]]];
    t.sources[plan::of[std_sources]];
    t.arch[a];
    t.mode["release"];
    t.output[plan::join[[out_dir, a, "/std"]]];
    t.depends[sigc];
    return t;
}

/*
 * libsig: std and term packaged (sigc build --lib) as an installed toolchain
 * ships them, in build/libsig/<target>: libsig.a, iface/, libsig.manifest.
 * The tool drivers stay out (sigc build/fmt/nit/test compile those on their
 * own); make install packages the same way straight into the install root.
 * Which modules: sigma/lib/LIBSIG, which the Makefile reads too.
 */
func libsig_for[a: str, dir: str, sigc: plan::Target] return[plan::Target] {
    expr t = plan::library[plan::join[["libsig_", a]], "sigma/lib", plan::join[["build/libsig/", dir]]];
    t.package_name["sig"];
    t.dynamic[true];
    // sigma/lib/LIBSIG: "only PREFIX" / "exclude PREFIX" lines
    expr sel = plan::lines["sigma/lib/LIBSIG"];
    over[i = 0 until sel.len[]] {
        expr ln = sel.get[i as i64];
        if[ln.len > 5 && ln[0 until 5] == "only "] {
            t.only[ln[5 until ln.len]];
        } elif[ln.len > 8 && ln[0 until 8] == "exclude "] {
            t.exclude[ln[8 until ln.len]];
        };
    };
    t.arch[a];
    t.mode["release"];
    t.depends[sigc];
    return t;
}

func example[dir: str, name: str, a: str, std: plan::Target] {
    expr t = plan::target[plan::join[[name, "_", a]]];
    t.source[plan::join[["examples/", dir, "/", name, ".sig"]]];
    t.arch[a];
    t.mode["release"];
    t.output[plan::join[[out_dir, a, "/", name]]];
    t.depends[std];
}

func main[] {
    expr fe_modules   = plan::lines["bootstrap/frozen/production/MODULES"];
    expr prod_modules = plan::lines["sigma/compiler/MODULES"];

    expr feprep = plan::target["feprep"];
    seed_object[feprep, "tools/compiler-tools/feprep.sig", "build/tools/feprep"];
    feprep.run[
        plan::of[["sh", "tools/compiler-tools/x86.sh", "ld", "build/tools/feprep.raw.o", "-o", "build/tools/feprep"]],
        plan::of[["build/tools/feprep.raw.o"]],
        plan::of[["build/tools/feprep"]],
    ];

    expr sigc = plan::target["sigc"];
    sigc.depends[feprep];
    mut prepped = plan::list[];
    mut objs    = plan::list[];
    over[i = 0 until fe_modules.len[]] {
        expr m = fe_modules.get[i as i64];
        prepped.push[plan::join[[fe, m, ".sig"]]];
        prepped.push[plan::join[[fe, m, ".keep"]]];
        objs.push[plan::join[[fe, m, ".o"]]];
    };
    sigc.run[
        plan::concat[plan::of[["build/tools/feprep", "bootstrap/frozen/production", "build/fe"]], fe_modules],
        plan::glob["bootstrap/frozen/production/*.sig"],
        prepped,
    ];
    over[i = 0 until fe_modules.len[]] {
        fe_module[sigc, fe_modules.get[i as i64]];
    };
    sigc.run[
        plan::concat[
            plan::concat[plan::of[["sh", "tools/compiler-tools/x86.sh", "ld"]], objs],
            plan::of[["-o", "build/sigc0"]],
        ],
        objs,
        plan::of[["build/sigc0"]],
    ];
    mut prod_files = plan::list[];
    over[i = 0 until prod_modules.len[]] {
        prod_files.push[plan::join[["sigma/compiler/", prod_modules.get[i as i64], ".sig"]]];
    };
    // Zork's data: the lexicon, and std::zork's @zork declarations (book 23.21)
    expr zork_registry = plan::concat[
        plan::concat[plan::glob["sigma/zork/registry/*.reg"], plan::glob["sigma/lib/std/zork/*.sig"]],
        plan::glob["sigma/compiler/infrastructure/lexer/unicode/*.txt"],
    ];
    expr stage1_in = plan::concat[
        plan::concat[prod_files, zork_registry],
        // the backend makes the compiler's code: a new sigil is a new compiler
        plan::of[["sigma/compiler/core/defs.sig", "build/sigc0", "build/sigil", "tools/compiler-tools/stage1.sh"]],
    ];
    sigc.run[
        plan::concat[
            plan::of[["sh", "tools/compiler-tools/stage1.sh"]],
            prod_files,
        ],
        stage1_in,
        plan::of[["build/fe/sigc"]],
    ];
    expr install_in = plan::concat[
        plan::concat[prod_files, zork_registry],
        plan::of[[
            "sigma/compiler/core/defs.sig",
            "build/fe/sigc",
            "build/sigil",
            "tools/compiler-tools/install_sigc.sh",
        ]],
    ];
    sigc.run[plan::of[["sh", "tools/compiler-tools/install_sigc.sh"]], install_in, plan::of[["build/sigc"]]];

    expr s64  = std_for["x86_64", sigc];
    expr sa64 = std_for["aarch64", sigc];
    expr srv  = std_for["riscv64", sigc];
    libsig_for["x86_64", "amd64", sigc];
    libsig_for["aarch64", "arm64", sigc];
    libsig_for["riscv64", "rv64", sigc];
    expr examples: array[str, 15] = [
        "hello",
        "primes",
        "billion",
        "siglisp",
        "cstats",
        "life",
        "radio",
        "brainfuck",
        "calculator",
        "editor",
        "goto",
        "hash_map",
        "json_parser",
        "linked_list",
        "tracker_synth",
    ];
    expr dirs: array[str, 15] = [
        "basics",
        "basics",
        "basics",
        "apps",
        "c-interop",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
        "apps",
    ];
    over[i = 0 until examples.len] {
        example[dirs[i], examples[i], "x86_64", s64];
        example[dirs[i], examples[i], "aarch64", sa64];
        example[dirs[i], examples[i], "riscv64", srv];
    };
    // the book as a PDF, on demand (sigc book): pandoc + typst, no LaTeX
    plan::task["book", plan::of[["build/sigc", "run", "tools/documentation/book_pdf.sigs"]]];
    plan::emit[];
}
