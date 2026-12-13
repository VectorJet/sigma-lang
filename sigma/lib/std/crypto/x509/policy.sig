/*
 * std/crypto/x509/policy — the certificate policy tree (RFC 5280 §6.1).
 */

mode[functional];

use[std::crypto::der];
use[std::alloc::heap];
use[std::crypto::x509];

// The valid_policy_tree. OIDs are stored inline (content bytes, at most
// MAX_OID); an empty OID stands for anyPolicy.
store PolicyTree {
    mut count:    i64;
    mut depth:    array[i64, 96];
    mut parent:   array[i64, 96];
    mut alive:    array[bool, 96];
    mut oid:      array[u8, 3072];  // MAX_NODES * MAX_OID
    mut oid_len:  array[i64, 96];
    mut exp:      array[u8, 24576]; // MAX_NODES * MAX_EXPECTED * MAX_OID
    mut exp_len:  array[i64, 768];
    mut exp_n:    array[i64, 96];
    mut overflow: bool;
    mut empty:    bool;
}

private func tree_oid_eq[t: PolicyTree, k: i64, o: slice[u8]] return[bool] {
    if[t.oid_len[k] != (o.len as i64)] { return false; };
    over[i = 0 until o.len] {
        if[t.oid[((k * MAX_OID) as u64) + i] != o[i]] { return false; };
    };
    return true;
}

private func tree_oid_copy[t: PolicyTree, k: i64, out: mut slice[u8]] return[i64] {
    over[i = 0 until (t.oid_len[k] as u64)] { set out[i] = t.oid[((k * MAX_OID) as u64) + i]; };
    return t.oid_len[k];
}

private func tree_exp_copy[t: PolicyTree, k: i64, j: i64, out: mut slice[u8]] return[i64] {
    expr base = (k * MAX_EXPECTED + j) * MAX_OID;
    expr n    = t.exp_len[k * MAX_EXPECTED + j];
    over[i = 0 until (n as u64)] { set out[i] = t.exp[(base as u64) + i]; };
    return n;
}

private func is_any[o: slice[u8]] return[bool] { return o.len == 0; }

// anyPolicy is stored as the empty OID
private func policy_key[b: slice[u8], oid: der::Tlv, out: mut slice[i64]] {
    if[oid_is[b, oid, OID_ANY_POLICY[..]]] {
        set out[0] = oid.start;
        set out[1] = 0;
    } else {
        set out[0] = oid.start;
        set out[1] = oid.len;
    };
}

private func tree_add[t: PolicyTree, depth: i64, parent: i64, oid: slice[u8]] return[i64] {
    if[t.count >= MAX_NODES || (oid.len as i64) > MAX_OID] { set t.overflow = true; return 0 - 1; };
    expr k = t.count;
    set t.count += 1;
    set t.depth[k]   = depth;
    set t.parent[k]  = parent;
    set t.alive[k]   = true;
    set t.oid_len[k] = oid.len as i64;
    over[i = 0 until oid.len] { set t.oid[((k * MAX_OID) as u64) + i] = oid[i]; };
    set t.exp_n[k]                  = 1;
    set t.exp_len[k * MAX_EXPECTED] = oid.len as i64;
    over[i = 0 until oid.len] { set t.exp[((k * MAX_EXPECTED * MAX_OID) as u64) + i] = oid[i]; };
    return k;
}

private func exp_add[t: PolicyTree, k: i64, oid: slice[u8]] {
    expr j = t.exp_n[k];
    if[j >= MAX_EXPECTED] { set t.overflow = true; return; };
    expr base = (k * MAX_EXPECTED + j) * MAX_OID;
    over[i = 0 until oid.len] { set t.exp[(base as u64) + i] = oid[i]; };
    set t.exp_len[k * MAX_EXPECTED + j] = oid.len as i64;
    set t.exp_n[k]                      = j + 1;
}

private func exp_contains[t: PolicyTree, k: i64, oid: slice[u8]] return[bool] {
    mut e: array[u8, 32];
    over[j = 0 until (t.exp_n[k] as u64)] {
        expr n = tree_exp_copy[t, k, j as i64, e[..]];
        if[bytes_eq[e[0 until (n as u64)], oid]] { return true; };
    };
    return false;
}

private func has_child_with[t: PolicyTree, k: i64, oid: slice[u8]] return[bool] {
    over[c = 0 until (t.count as u64)] {
        if[t.alive[c] && t.parent[c] == k && tree_oid_eq[t, c as i64, oid]] { return true; };
    };
    return false;
}

// delete nodes of depth < `below` without children, repeatedly; and
// descendants of deleted nodes
private func tree_prune[t: PolicyTree, below: i64] {
    mut d = below - 1;
    limit[d >= 0] {
        over[k = 0 until (t.count as u64)] {
            if[t.alive[k] && t.depth[k] == d] {
                mut has = false;
                over[c = 0 until (t.count as u64)] {
                    if[t.alive[c] && t.parent[c] == (k as i64)] { set has = true; };
                };
                if[!has] { set t.alive[k] = false; };
            };
        };
        set d -= 1;
    };
    // orphans
    over[k = 0 until (t.count as u64)] {
        if[t.alive[k] && t.parent[k] >= 0 && !t.alive[t.parent[k]]] { set t.alive[k] = false; };
    };
    if[!t.alive[0]] { set t.empty = true; };
}

private func tree_kill_subtree[t: PolicyTree, k: i64] {
    set t.alive[k] = false;
    over[c = 0 until (t.count as u64)] {
        if[t.alive[c] && t.parent[c] == k] { tree_kill_subtree[t, c as i64]; };
    };
}

store PolicyState {
    mut explicit_policy: i64;
    mut inhibit_any:     i64;
    mut policy_mapping:  i64;
}

private func min_i64[a: i64, b: i64] return[i64] { if[a < b] { return a; }; return b; }

// Run §6.1.3 (d)–(f) and §6.1.4 (a)–(j) for the certificate at position i
// (1-based from the anchor) of an n-certificate path.
private func policy_step[b: slice[u8], c: Certificate, i: i64, n: i64, t: PolicyTree, s: PolicyState] return[bool] {
    expr self_issued = is_self_issued[b, c];
    if[c.x.has_policies && !t.empty] {
        mut seq = der::tlv[];
        match der::expect[b, c.x.cp_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
        expr start_count = t.count;
        mut cert_any     = false;
        mut at           = seq.start;
        limit[at < seq.next] {
            mut info = der::tlv[];
            mut oid  = der::tlv[];
            match der::expect[b, at, SEQUENCE, info] { Ok[x] => {}, Err[e] => { return false; } };
            match der::expect[b, info.start, OID, oid] { Ok[x] => {}, Err[e] => { return false; } };
            if[oid_is[b, oid, OID_ANY_POLICY[..]]] {
                set cert_any = true;
            } else {
                expr p = content[b, oid];
                // (d)(1)(i): parents whose expected set contains P
                mut matched = false;
                over[k = 0 until (start_count as u64)] {
                    if[t.alive[k] && t.depth[k] == i - 1 && exp_contains[t, k as i64, p]] {
                        tree_add[t, i, k as i64, p];
                        set matched = true;
                    };
                };
                // (d)(1)(ii): else under an anyPolicy parent
                if[!matched] {
                    over[k = 0 until (start_count as u64)] {
                        if[t.alive[k] && t.depth[k] == i - 1 && t.oid_len[k] == 0] {
                            tree_add[t, i, k as i64, p];
                        };
                    };
                };
            };
            set at = info.next;
        };
        // (d)(2)
        if[cert_any && (s.inhibit_any > 0 || (i < n && self_issued))] {
            over[k = 0 until (start_count as u64)] {
                if[t.alive[k] && t.depth[k] == i - 1] {
                    over[j = 0 until (t.exp_n[k] as u64)] {
                        mut e: array[u8, 32];
                        expr el = tree_exp_copy[t, k as i64, j as i64, e[..]];
                        expr ev = e[0 until (el as u64)];
                        if[!has_child_with[t, k as i64, ev]] { tree_add[t, i, k as i64, ev]; };
                    };
                };
            };
        };
        // (d)(3)
        tree_prune[t, i];
        if[t.overflow] { return false; };
    } elif[!c.x.has_policies] {
        // (e)
        set t.empty = true;
    };
    // (f)
    if[s.explicit_policy <= 0 && t.empty] { return false; };
    if[i == n] { return true; };

    // §6.1.4 preparation for the next certificate
    if[c.x.pm_len > 0] {
        mut seq = der::tlv[];
        match der::expect[b, c.x.pm_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
        // (a): anyPolicy may not be mapped
        mut at = seq.start;
        limit[at < seq.next] {
            mut m  = der::tlv[];
            mut a  = der::tlv[];
            mut sd = der::tlv[];
            match der::expect[b, at, SEQUENCE, m] { Ok[x] => {}, Err[e] => { return false; } };
            match der::expect[b, m.start, OID, a] { Ok[x] => {}, Err[e] => { return false; } };
            match der::expect[b, a.next, OID, sd] { Ok[x] => {}, Err[e] => { return false; } };
            if[oid_is[b, a, OID_ANY_POLICY[..]] || oid_is[b, sd, OID_ANY_POLICY[..]]] { return false; };
            set at = m.next;
        };
        if[!t.empty] {
            // (b): per distinct issuerDomainPolicy
            set at = seq.start;
            limit[at < seq.next] {
                mut m = der::tlv[];
                mut a = der::tlv[];
                match der::expect[b, at, SEQUENCE, m] { Ok[x] => {}, Err[e] => { return false; } };
                match der::expect[b, m.start, OID, a] { Ok[x] => {}, Err[e] => { return false; } };
                expr idp = content[b, a];
                // first occurrence only
                mut first = true;
                mut q     = seq.start;
                limit[q < at] {
                    mut m2 = der::tlv[];
                    mut a2 = der::tlv[];
                    match der::expect[b, q, SEQUENCE, m2] { Ok[x] => {}, Err[e] => { return false; } };
                    match der::expect[b, m2.start, OID, a2] { Ok[x] => {}, Err[e] => { return false; } };
                    if[bytes_eq[content[b, a2], idp]] { set first = false; };
                    set q = m2.next;
                };
                if[first] { map_policy[b, seq, idp, t, i, s.policy_mapping]; };
                set at = m.next;
            };
            if[s.policy_mapping <= 0] { tree_prune[t, i]; };
            if[t.overflow] { return false; };
        };
    };
    // (h)
    if[!self_issued] {
        if[s.explicit_policy > 0] { set s.explicit_policy -= 1; };
        if[s.policy_mapping > 0] { set s.policy_mapping -= 1; };
        if[s.inhibit_any > 0] { set s.inhibit_any -= 1; };
    };
    // (i)
    if[c.x.require_explicit >= 0] { set s.explicit_policy = min_i64[s.explicit_policy, c.x.require_explicit]; };
    if[c.x.inhibit_mapping >= 0] { set s.policy_mapping = min_i64[s.policy_mapping, c.x.inhibit_mapping]; };
    // (j)
    if[c.x.inhibit_any >= 0] { set s.inhibit_any = min_i64[s.inhibit_any, c.x.inhibit_any]; };
    return true;
}

// §6.1.4 (b) for one issuerDomainPolicy `idp` of the mappings in `seq`
private func map_policy[b: slice[u8], seq: der::Tlv, idp: slice[u8], t: PolicyTree, i: i64, policy_mapping: i64] {
    expr before = t.count;
    mut found   = false;
    over[k = 0 until (before as u64)] {
        if[t.alive[k] && t.depth[k] == i && tree_oid_eq[t, k as i64, idp]] {
            set found = true;
            if[policy_mapping > 0] {
                set t.exp_n[k] = 0;
                policy_add_mapped[b, seq, idp, t, k as i64];
            } else {
                tree_kill_subtree[t, k as i64];
            };
        };
    };
    if[found || policy_mapping <= 0] { return; };
    over[k = 0 until (before as u64)] {
        if[t.alive[k] && t.depth[k] == i && t.oid_len[k] == 0] {
            expr nk = tree_add[t, i, t.parent[k], idp];
            if[nk >= 0] {
                set t.exp_n[nk] = 0;
                policy_add_mapped[b, seq, idp, t, nk];
            };
        };
    };
}

private func policy_add_mapped[b: slice[u8], seq: der::Tlv, idp: slice[u8], t: PolicyTree, k: i64] {
    mut at = seq.start;
    limit[at < seq.next] {
        mut m  = der::tlv[];
        mut a  = der::tlv[];
        mut sd = der::tlv[];
        match der::expect[b, at, SEQUENCE, m] { Ok[x] => {}, Err[e] => { return; } };
        match der::expect[b, m.start, OID, a] { Ok[x] => {}, Err[e] => { return; } };
        match der::expect[b, a.next, OID, sd] { Ok[x] => {}, Err[e] => { return; } };
        if[bytes_eq[content[b, a], idp] && !exp_contains[t, k, content[b, sd]]] {
            exp_add[t, k, content[b, sd]];
        };
        set at = m.next;
    };
}

// Does the caller's initial policy set (concatenated DER OIDs) contain p?
private func user_set_has[set_der: slice[u8], p: slice[u8]] return[bool] {
    mut at: i64 = 0;
    limit[at < (set_der.len as i64)] {
        mut o = der::tlv[];
        match der::expect[set_der, at, OID, o] { Ok[x] => {}, Err[e] => { return false; } };
        if[oid_is[set_der, o, OID_ANY_POLICY[..]] && p.len == 0] { return true; };
        if[bytes_eq[content[set_der, o], p]] { return true; };
        set at = o.next;
    };
    return false;
}

private func user_set_any[set_der: slice[u8]] return[bool] {
    return set_der.len == 0 || user_set_has[set_der, set_der[0 until 0]];
}

// The policy check for a whole path; path[n-1] is the certificate issued
// by the anchor, path[0] the target.
internal func check_policies[
    b: slice[u8],
    certs: slice[Certificate],
    path: slice[i64],
    n: i64,
    opts: Options,
] return[bool] {
    if[n == 0] { return true; };
    // The tree is ~33 KiB: keep it off the stack (TLS verification runs on
    // task stacks). Zeroed memory is the same empty tree as the
    // PolicyTree[count = 0, ...] literal.
    expr size     = sizeof(PolicyTree) as i64;
    mut allocator = heap::default_allocator[];
    @unsafe {
        expr p = match allocator.alloc_addr[size, 16] {
            Ok[v] => v,
            Err[e] => { return false; },
        };
        mut bytes = view[bitcast[p, ptr[u8]], size];
        over[i = 0 until (size as u64)] { set bytes[i] = 0; };
        expr ok = check_policies_tree[b, certs, path, n, opts, deref[bitcast[p, ptr[PolicyTree]]]];
        allocator.free_addr[p, size, 16];
        return ok;
    };
}

private func check_policies_tree[
    b: slice[u8],
    certs: slice[Certificate],
    path: slice[i64],
    n: i64,
    opts: Options,
    t: PolicyTree,
] return[bool] {
    tree_add[t, 0, 0 - 1, b[0 until 0]];
    mut s = PolicyState[explicit_policy = n + 1, inhibit_any = n + 1, policy_mapping = n + 1];
    if[opts.explicit_policy] { set s.explicit_policy = 0; };
    if[opts.any_policy_inhibit] { set s.inhibit_any = 0; };
    if[opts.policy_mapping_inhibit] { set s.policy_mapping = 0; };
    mut i: i64 = 1;
    limit[i <= n] {
        expr c = certs[path[n - i]];
        if[!policy_step[b, c, i, n, t, s]] { return false; };
        set i += 1;
    };
    // §6.1.5 wrap-up
    expr leaf = certs[path[0]];
    if[s.explicit_policy > 0] { set s.explicit_policy -= 1; };
    if[leaf.x.require_explicit == 0] { set s.explicit_policy = 0; };
    expr user = opts.initial_policies as slice[u8];
    if[!t.empty && !user_set_any[user]] {
        // (g)(iii): nodes whose parent is anyPolicy form valid_policy_node_set
        expr before       = t.count;
        mut any_leaf: i64 = 0 - 1;
        over[k = 0 until (before as u64)] {
            if[t.alive[k] && t.parent[k] >= 0 && t.oid_len[t.parent[k]] == 0] {
                mut ob: array[u8, 32];
                expr ol = tree_oid_copy[t, k as i64, ob[..]];
                expr o  = ob[0 until (ol as u64)];
                if[o.len != 0 && !user_set_has[user, o]] { tree_kill_subtree[t, k as i64]; };
            };
            if[t.alive[k] && t.depth[k] == n && t.oid_len[k] == 0] { set any_leaf = k as i64; };
        };
        if[any_leaf >= 0] {
            mut at: i64 = 0;
            limit[at < (user.len as i64)] {
                mut o = der::tlv[];
                match der::expect[user, at, OID, o] { Ok[x] => {}, Err[e] => { return false; } };
                expr p      = content[user, o];
                mut present = false;
                over[k = 0 until (t.count as u64)] {
                    if[t.alive[k] && t.depth[k] == n && t.parent[k] >= 0 && t.oid_len[t.parent[k]] == 0 &&
                        tree_oid_eq[t, k as i64, p]] { set present = true; };
                };
                if[!present] { tree_add[t, n, t.parent[any_leaf], p]; };
                set at = o.next;
            };
            set t.alive[any_leaf] = false;
        };
        tree_prune[t, n];
        // a tree with only interior nodes left has no valid policies
        mut leaves = false;
        over[k = 0 until (t.count as u64)] {
            if[t.alive[k] && t.depth[k] == n] { set leaves = true; };
        };
        if[!leaves] { set t.empty = true; };
        if[t.overflow] { return false; };
    };
    if[!t.empty && user_set_any[user]] {
        // keep NULL-ness accurate
        mut leaves = false;
        over[k = 0 until (t.count as u64)] {
            if[t.alive[k] && t.depth[k] == n] { set leaves = true; };
        };
        if[!leaves] { set t.empty = true; };
    };
    return s.explicit_policy > 0 || !t.empty;
}
