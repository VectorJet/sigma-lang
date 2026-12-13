// ═════════════════════════════════════════════════════════════════════════════
// test_hash_map_resize.sig — Resize/grow hash map test
//
// Tests:
//   1. Insert 5 entries into small table (8 buckets)
//   2. Verify all entries retrievable
//   3. grow() to a larger table (32 buckets) with rehashing
//   4. Verify all entries still retrievable via big table
//   5. Insert more entries into big table, verify
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: --- Resize/Grow Test ---\n  inserted 5 entries into small table (8 buckets)\n  pre-grow: a=10 b=20 c=30 d=40 e=50 ok\n  grow() to 32 buckets, flag=1\n  post-grow: a=10 b=20 c=30 d=40 e=50\n  post-grow insert: x=70 y=80 z=90\n  contains checks: all ok\n  update a->999: get_big[a]=999\nAll resize tests passed.\n

use[std.io];

// ─── Small table constants ─────────────────────────────────────────────────────
const[int][BUCKET_COUNT]  = 8;
const[int][ENTRY_QW]      = 4;
const[int][MAX_ENTRIES]   = 32;
const[int][MAX_KEY_BYTES] = 256;

// ─── Big table constants ───────────────────────────────────────────────────────
const[int][BIG_BUCKET_COUNT]  = 32;
const[int][BIG_ENTRY_QW]      = 4;
const[int][BIG_MAX_ENTRIES]   = 64;
const[int][BIG_MAX_KEY_BYTES] = 1024;

// ─── Small table state ─────────────────────────────────────────────────────────
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_KEY_BYTES];

// ─── Big table state ──────────────────────────────────────────────────────────
vec[int][big_buckets] size[BIG_BUCKET_COUNT + 1];
vec[int][big_entries] size[BIG_MAX_ENTRIES * BIG_ENTRY_QW + 2];
vec[byte][big_kbytes] size[BIG_MAX_KEY_BYTES];

// ─── Grow flag: 0 = using small, 1 = using big ───────────────────────────────
vec[int][grow_flag] size[1];

vec[byte][key_buf] size[64];

// ─── djb2 hash ─────────────────────────────────────────────────────────────────
declare func[hash(kp, klen)] return[num] {
    mut expr[h] = 5381;
    mut expr[i] = 0;
    limit[][i < klen][] {
        expr[b] = deref[kp + i];
        op set[h] = h * 33 + b;
        op set[i] = i + 1;
    }
    h
}

declare func[bucket_idx(hval, bcount)] return[num] {
    hval % bcount + 1
}

// ─── key_eq (shared by small and big table) ────────────────────────────────────
declare func[key_eq(kp1, len1, kp2, len2)] return[num] {
    if[len1 != len2] {
        0
    } else {
        mut expr[is_match] = 1;
        mut expr[i] = 0;
        limit[][i < len1][] {
            if[is_match == 1] {
                if[deref[kp1 + i] != deref[kp2 + i]] {
                    op set[is_match] = 0;
                };
            };
            op set[i] = i + 1;
        }
        is_match
    }
}

// ─── store_key (small table) ──────────────────────────────────────────────────
declare func[store_key(kp, klen)] return[num] {
    expr[at] = entries[1];
    op set[entries[1]] = entries[1] + klen;
    mut expr[i] = 0;
    limit[][i < klen][] {
        op set[kbytes[at + i]] = deref[kp + i];
        op set[i] = i + 1;
    }
    addr[kbytes] + at
}

// ─── store_key_big (big table) ────────────────────────────────────────────────
declare func[store_key_big(kp, klen)] return[num] {
    expr[at] = big_entries[1];
    op set[big_entries[1]] = big_entries[1] + klen;
    mut expr[i] = 0;
    limit[][i < klen][] {
        op set[big_kbytes[at + i]] = deref[kp + i];
        op set[i] = i + 1;
    }
    addr[big_kbytes] + at
}

// ─── init (small table) ───────────────────────────────────────────────────────
declare func[init()] return[void] {
    op set[entries[0]] = 2;
    op set[entries[1]] = 0;
    op set[grow_flag[0]] = 0;  // grow_flag = 0
    mut expr[i] = 1;
    limit[][i <= BUCKET_COUNT][] {
        op set[buckets[i]] = 0;
        op set[i] = i + 1;
    }
}

// ─── put (small table) ────────────────────────────────────────────────────────
declare func[put(kp, klen, val)] return[void] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BUCKET_COUNT];
    mut expr[prev] = 0;
    mut expr[e] = buckets[slot];
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = entries[e];
            expr[elen] = entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[entries[e + 2]] = val;
                op set[found] = 1;
            } else {
                op set[prev] = e;
                op set[e] = entries[e + 3];
            };
        };
    }
    if[e == 0] {
        expr[ne] = entries[0];
        op set[entries[0]] = entries[0] + ENTRY_QW;
        expr[ks] = store_key[kp, klen];
        op set[entries[ne]]     = ks;
        op set[entries[ne + 1]] = klen;
        op set[entries[ne + 2]] = val;
        op set[entries[ne + 3]] = 0;
        if[prev == 0] {
            op set[buckets[slot]] = ne;
        } else {
            op set[entries[prev + 3]] = ne;
        };
    };
}

// ─── get (small table) ────────────────────────────────────────────────────────
declare func[get(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BUCKET_COUNT];
    mut expr[e] = buckets[slot];
    mut expr[result] = 0;
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = entries[e];
            expr[elen] = entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[result] = entries[e + 2];
                op set[found] = 1;
            } else {
                op set[e] = entries[e + 3];
            };
        };
    }
    result
}

// ─── contains (small table) ───────────────────────────────────────────────────
declare func[contains(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BUCKET_COUNT];
    mut expr[e] = buckets[slot];
    mut expr[result] = 0;
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = entries[e];
            expr[elen] = entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[result] = 1;
                op set[found] = 1;
            } else {
                op set[e] = entries[e + 3];
            };
        };
    }
    result
}

// ─── grow() — rehash all small-table entries into big table ───────────────────
declare func[grow()] return[void] {
    // Init big table
    op set[big_entries[0]] = 2;
    op set[big_entries[1]] = 0;
    mut expr[i] = 1;
    limit[][i <= BIG_BUCKET_COUNT][] {
        op set[big_buckets[i]] = 0;
        op set[i] = i + 1;
    }

    // Walk all entries from small table, rehash into big table
    // Entries are stored at indices 2..entries[0]-1 (step ENTRY_QW)
    // Each entry: [key_ptr, key_len, value, next_idx]
    // The 'next_idx' field links within chains — we ignore it for
    // linear iteration and reinsert everything with new bucket assignment.
    mut expr[e] = 2;
    limit[][e < entries[0]][] {
        expr[kp] = entries[e];
        expr[klen] = entries[e + 1];
        expr[val] = entries[e + 2];

        // Rehash to big table
        expr[hval] = hash[kp, klen];
        expr[slot] = bucket_idx[hval, BIG_BUCKET_COUNT];

        // Allocate new entry in big table
        expr[ne] = big_entries[0];
        op set[big_entries[0]] = big_entries[0] + BIG_ENTRY_QW;

        // Copy key data into big_kbytes
        expr[ks_at] = big_entries[1];
        op set[big_entries[1]] = big_entries[1] + klen;
        mut expr[j] = 0;
        limit[][j < klen][] {
            op set[big_kbytes[ks_at + j]] = deref[kp + j];
            op set[j] = j + 1;
        }

        // Write entry (head-insert into chain)
        op set[big_entries[ne]]     = addr[big_kbytes] + ks_at;
        op set[big_entries[ne + 1]] = klen;
        op set[big_entries[ne + 2]] = val;
        op set[big_entries[ne + 3]] = big_buckets[slot];
        op set[big_buckets[slot]]   = ne;

        op set[e] = e + ENTRY_QW;
    }

    // Set grow flag
    op set[grow_flag[0]] = 1;
}

// ─── get_big(kp, klen) — get from big table after grow ────────────────────────
declare func[get_big(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BIG_BUCKET_COUNT];
    mut expr[e] = big_buckets[slot];
    mut expr[result] = 0;
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = big_entries[e];
            expr[elen] = big_entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[result] = big_entries[e + 2];
                op set[found] = 1;
            } else {
                op set[e] = big_entries[e + 3];
            };
        };
    }
    result
}

// ─── put_big(kp, klen, val) — insert into big table after grow ────────────────
declare func[put_big(kp, klen, val)] return[void] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BIG_BUCKET_COUNT];
    mut expr[prev] = 0;
    mut expr[e] = big_buckets[slot];
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = big_entries[e];
            expr[elen] = big_entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[big_entries[e + 2]] = val;
                op set[found] = 1;
            } else {
                op set[prev] = e;
                op set[e] = big_entries[e + 3];
            };
        };
    }
    if[e == 0] {
        expr[ne] = big_entries[0];
        op set[big_entries[0]] = big_entries[0] + BIG_ENTRY_QW;
        expr[ks] = store_key_big[kp, klen];
        op set[big_entries[ne]]     = ks;
        op set[big_entries[ne + 1]] = klen;
        op set[big_entries[ne + 2]] = val;
        op set[big_entries[ne + 3]] = 0;
        if[prev == 0] {
            op set[big_buckets[slot]] = ne;
        } else {
            op set[big_entries[prev + 3]] = ne;
        };
    };
}

// ─── contains_big(kp, klen) — check big table after grow ──────────────────────
declare func[contains_big(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval, BIG_BUCKET_COUNT];
    mut expr[e] = big_buckets[slot];
    mut expr[result] = 0;
    mut expr[found] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = big_entries[e];
            expr[elen] = big_entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[result] = 1;
                op set[found] = 1;
            } else {
                op set[e] = big_entries[e + 3];
            };
        };
    }
    result
}

// ═════════════════════════════════════════════════════════════════════════════
// main
// ═════════════════════════════════════════════════════════════════════════════
declare func[main()] return[void] {
    // Setup keys: "a" at 0, "b" at 4, "c" at 8, "d" at 12, "e" at 16
    // Using 4-byte spacing even though keys are len=1 (keeps it simple)
    op set[deref[addr[key_buf] + 0]]  = 97;   // a
    op set[deref[addr[key_buf] + 4]]  = 98;   // b
    op set[deref[addr[key_buf] + 8]]  = 99;   // c
    op set[deref[addr[key_buf] + 12]] = 100;  // d
    op set[deref[addr[key_buf] + 16]] = 101;  // e

    // Extra keys for post-grow: "x" at 20, "y" at 24, "z" at 28
    op set[deref[addr[key_buf] + 20]] = 120;  // x
    op set[deref[addr[key_buf] + 24]] = 121;  // y
    op set[deref[addr[key_buf] + 28]] = 122;  // z

    eval init[];

    op io.out[str]["--- Resize/Grow Test ---\n"];

    // 1. Insert 5 entries into small table
    eval put[addr[key_buf], 1, 10];       // a -> 10
    eval put[addr[key_buf] + 4, 1, 20];   // b -> 20
    eval put[addr[key_buf] + 8, 1, 30];   // c -> 30
    eval put[addr[key_buf] + 12, 1, 40];  // d -> 40
    eval put[addr[key_buf] + 16, 1, 50];  // e -> 50

    // 2. Verify before grow
    expr[v_a] = get[addr[key_buf], 1];
    expr[v_b] = get[addr[key_buf] + 4, 1];
    expr[v_c] = get[addr[key_buf] + 8, 1];
    expr[v_d] = get[addr[key_buf] + 12, 1];
    expr[v_e] = get[addr[key_buf] + 16, 1];

    if[v_a != 10] { op io.out[str]["FAIL: a before grow\n"]; halt; };
    if[v_b != 20] { op io.out[str]["FAIL: b before grow\n"]; halt; };
    if[v_c != 30] { op io.out[str]["FAIL: c before grow\n"]; halt; };
    if[v_d != 40] { op io.out[str]["FAIL: d before grow\n"]; halt; };
    if[v_e != 50] { op io.out[str]["FAIL: e before grow\n"]; halt; };

    op io.out[str]["  inserted 5 entries into small table (8 buckets)\n"];
    op io.out[str]["  pre-grow: a="]; op io.out[int][v_a];
    op io.out[str][" b="]; op io.out[int][v_b];
    op io.out[str][" c="]; op io.out[int][v_c];
    op io.out[str][" d="]; op io.out[int][v_d];
    op io.out[str][" e="]; op io.out[int][v_e]; op io.out[str][" ok\n"];

    // 3. Grow to 32 buckets
    eval grow[];

    expr[flag] = grow_flag[0];
    op io.out[str]["  grow() to "];
    op io.out[int][BIG_BUCKET_COUNT];
    op io.out[str][" buckets, flag="];
    op io.out[int][flag]; op io.out[str]["\n"];

    if[flag != 1] {
        op io.out[str]["FAIL: grow flag not set\n"]; halt;
    };

    // 4. Verify all entries still retrievable via big table
    expr[v_a2] = get_big[addr[key_buf], 1];
    expr[v_b2] = get_big[addr[key_buf] + 4, 1];
    expr[v_c2] = get_big[addr[key_buf] + 8, 1];
    expr[v_d2] = get_big[addr[key_buf] + 12, 1];
    expr[v_e2] = get_big[addr[key_buf] + 16, 1];

    op io.out[str]["  post-grow: a="]; op io.out[int][v_a2];
    op io.out[str][" b="]; op io.out[int][v_b2];
    op io.out[str][" c="]; op io.out[int][v_c2];
    op io.out[str][" d="]; op io.out[int][v_d2];
    op io.out[str][" e="]; op io.out[int][v_e2]; op io.out[str]["\n"];

    if[v_a2 != 10] { op io.out[str]["FAIL: a after grow\n"]; halt; };
    if[v_b2 != 20] { op io.out[str]["FAIL: b after grow\n"]; halt; };
    if[v_c2 != 30] { op io.out[str]["FAIL: c after grow\n"]; halt; };
    if[v_d2 != 40] { op io.out[str]["FAIL: d after grow\n"]; halt; };
    if[v_e2 != 50] { op io.out[str]["FAIL: e after grow\n"]; halt; };

    // 5. Insert more entries into big table
    eval put_big[addr[key_buf] + 20, 1, 70];  // x -> 70
    eval put_big[addr[key_buf] + 24, 1, 80];  // y -> 80
    eval put_big[addr[key_buf] + 28, 1, 90];  // z -> 90

    expr[v_x] = get_big[addr[key_buf] + 20, 1];
    expr[v_y] = get_big[addr[key_buf] + 24, 1];
    expr[v_z] = get_big[addr[key_buf] + 28, 1];

    op io.out[str]["  post-grow insert: x="]; op io.out[int][v_x];
    op io.out[str][" y="]; op io.out[int][v_y];
    op io.out[str][" z="]; op io.out[int][v_z]; op io.out[str]["\n"];

    if[v_x != 70] { op io.out[str]["FAIL: x after grow insert\n"]; halt; };
    if[v_y != 80] { op io.out[str]["FAIL: y after grow insert\n"]; halt; };
    if[v_z != 90] { op io.out[str]["FAIL: z after grow insert\n"]; halt; };

    // 6. Contains checks on big table
    expr[c_x] = contains_big[addr[key_buf] + 20, 1];
    expr[c_z] = contains_big[addr[key_buf] + 28, 1];
    expr[c_none] = contains_big[addr[key_buf] + 4, 1];  // "b" from small table — should be found via grow

    if[c_x != 1] { op io.out[str]["FAIL: contains_big[x]\n"]; halt; };
    if[c_z != 1] { op io.out[str]["FAIL: contains_big[z]\n"]; halt; };
    if[c_none != 1] { op io.out[str]["FAIL: contains_big[b] (from pre-grow)\n"]; halt; };

    op io.out[str]["  contains checks: all ok\n"];

    // 7. Update a value in big table
    eval put_big[addr[key_buf], 1, 999];  // update "a" to 999
    expr[v_a3] = get_big[addr[key_buf], 1];
    if[v_a3 != 999] { op io.out[str]["FAIL: update a in big table\n"]; halt; };
    op io.out[str]["  update a->999: get_big[a]="];
    op io.out[int][v_a3]; op io.out[str]["\n"];

    op io.out[str]["All resize tests passed.\n"];
}
