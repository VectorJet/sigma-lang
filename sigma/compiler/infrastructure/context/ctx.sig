/*
 * infrastructure/context/ctx — the toolchain context: what the compiler knows
 * right now, as queries.
 *
 * The context holds no state. Every query is answered from the table that
 * already owns the fact (the driver's options, the type database, the parser
 * and semantic context stacks, the Zork frame) at the moment it is asked, so an
 * answer is never stale and nothing is cached across phases. A phase that needs
 * pipeline knowledge asks here instead of reading another module's globals or
 * comparing target-name strings.
 *
 *   target     ctx_target ctx_target_name ctx_target_is ctx_is_32bit
 *              ctx_ptr_bytes ctx_arch_matches
 *   options    ctx_opt_level ctx_debug ctx_freestanding ctx_no_runtime ctx_flag
 *   position   ctx_where ctx_origin (the construct stack itself: context/scope)
 */

// ── target ──────────────────────────────────────────────────────────────

// the target as a TGT_* constant; no --target is amd64
use[TGT_AMD64, TGT_ARM32, TGT_ARM64, TGT_RV64 from defs];
use[cstr_addr, cstr_at, cstr_eq, range_is from rt];
use[ty_psz from sigma::compiler::infrastructure::types::database];
use[gget_G_target from sigma::compiler::core::hooks];
use[gget_G_dbg, gget_G_free, gget_G_opt, gget_G_rtnone from sigma::compiler::driver::driver];

export func ctx_target[] return[i64] {
    expr t = gget_G_target[];
    if[t == 0 || cstr_eq[t, "amd64"] == 1] {
        return TGT_AMD64;
    };
    if[cstr_eq[t, "arm64"] == 1] {
        return TGT_ARM64;
    };
    if[cstr_eq[t, "rv64"] == 1] {
        return TGT_RV64;
    };
    if[cstr_eq[t, "arm32"] == 1] {
        return TGT_ARM32;
    };
    return 0;
}

// the driver's name for the target (amd64 / arm64 / rv64 / arm32)
export func ctx_target_name[] return[i64] {
    expr t = gget_G_target[];
    if[t == 0] {
        return cstr_addr["amd64"];
    };
    return t;
}

export func ctx_target_is[tgt: i64] return[i64] {
    if[ctx_target[] == tgt] {
        return 1;
    };
    return 0;
}

export func ctx_is_32bit[] return[i64] {
    if[ctx_ptr_bytes[] == 4] {
        return 1;
    };
    return 0;
}

// the size of a pointer on the target, as the type database lays it out
export func ctx_ptr_bytes[] return[i64] {
    return ty_psz[];
}

// does the architecture named by the byte range (p, n) mean this target?
// Accepts the driver's names and the triple spellings (x86_64, aarch64, riscv64).
export func ctx_arch_matches[p: i64, n: i64] return[i64] {
    if[range_is[p, n, cstr_at[ctx_target_name[]]] == 1] {
        return 1;
    };
    expr t = ctx_target[];
    if[t == TGT_AMD64 && range_is[p, n, "x86_64"] == 1] {
        return 1;
    };
    if[t == TGT_ARM64 && range_is[p, n, "aarch64"] == 1] {
        return 1;
    };
    if[t == TGT_RV64 && range_is[p, n, "riscv64"] == 1] {
        return 1;
    };
    return 0;
}

// ── options ─────────────────────────────────────────────────────────────

// the optimization level's letter or digit ('0' '1' '2' 's'), or 0 for sigil's default
export func ctx_opt_level[] return[i64] {
    @unsafe {
        expr o = cstr_addr[gget_G_opt[]];
        if[o == 0] {
            return 0;
        };
        return deref[bitcast[o +% 2, rawptr], u8] as i64;
    };
}

export func ctx_debug[] return[i64] {
    return gget_G_dbg[];
}

export func ctx_freestanding[] return[i64] {
    return gget_G_free[];
}

export func ctx_no_runtime[] return[i64] {
    return gget_G_rtnone[];
}

// ── position: where in the pipeline the question is asked ───────────────
