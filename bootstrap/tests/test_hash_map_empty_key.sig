// ═════════════════════════════════════════════════════════════════════════════
// test_hash_map_empty_key.sig — Empty string key test for hash_map
//
// Tests:
//   1. put["", 0, 42] — empty key
//   2. get["", 0] — should return 42
//   3. put["key", 3, 99] — regular key alongside empty
//   4. get["key", 3] — should return 99
//   5. get["", 0] after regular insert — should still return 42
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: --- Empty Key Test ---\n  put[""=42] ok\n  get[""]=42 (expected 42)\n  put[key=99] ok\n  get[key]=99 (expected 99)\n  get[""] still=42 (expected 42)\n  contains[empty]=1 (expected 1)\nAll empty key tests passed.\n

use[std.io];

// ─── Layout constants ──────────────────────────────────────────────────────────
const[int][BUCKET_COUNT]  = 8;
const[int][ENTRY_QW]      = 4;     // [key_ptr, key_len, val, next]
const[int][MAX_ENTRIES]   = 32;
const[int][MAX_KEY_BYTES] = 256;

// ─── Global state ──────────────────────────────────────────────────────────────
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_KEY_BYTES];
vec[byte][key_buf] size[32];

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

declare func[bucket_idx(hval)] return[num] {
    hval % BUCKET_COUNT + 1
}

// ─── key_eq ────────────────────────────────────────────────────────────────────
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

// ─── store_key ─────────────────────────────────────────────────────────────────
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

// ─── init ──────────────────────────────────────────────────────────────────────
declare func[init()] return[void] {
    op set[entries[0]] = 2;
    op set[entries[1]] = 0;
    mut expr[i] = 1;
    limit[][i <= BUCKET_COUNT][] {
        op set[buckets[i]] = 0;
        op set[i] = i + 1;
    }
}

// ─── put ───────────────────────────────────────────────────────────────────────
declare func[put(kp, klen, val)] return[void] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval];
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

// ─── get ───────────────────────────────────────────────────────────────────────
declare func[get(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval];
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

declare func[contains(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval];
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

// ═════════════════════════════════════════════════════════════════════════════
// main
// ═════════════════════════════════════════════════════════════════════════════
declare func[main()] return[void] {
    // Setup: "key" at offset 0
    op set[deref[addr[key_buf] + 0]] = 107;  // k
    op set[deref[addr[key_buf] + 1]] = 101;  // e
    op set[deref[addr[key_buf] + 2]] = 121;  // y

    eval init[];

    // 1. Test empty key
    eval put[addr[key_buf], 0, 42];
    expr[v1] = get[addr[key_buf], 0];
    if[v1 != 42] {
        op io.out[str]["FAIL: empty key get = "];
        op io.out[int][v1];
        op io.out[str][" (expected 42)\n"];
        halt;
    };

    // 2. Test regular key alongside empty key
    eval put[addr[key_buf], 3, 99];
    expr[v2] = get[addr[key_buf], 3];
    if[v2 != 99] {
        op io.out[str]["FAIL: regular key get = "];
        op io.out[int][v2];
        op io.out[str][" (expected 99)\n"];
        halt;
    };

    // 3. Verify empty key still accessible
    expr[v3] = get[addr[key_buf], 0];
    if[v3 != 42] {
        op io.out[str]["FAIL: empty key after regular insert = "];
        op io.out[int][v3];
        op io.out[str][" (expected 42)\n"];
        halt;
    };

    // 4. Verify contains works for empty key
    expr[c1] = contains[addr[key_buf], 0];
    if[c1 != 1] {
        op io.out[str]["FAIL: contains[empty] = 0 (expected 1)\n"];
        halt;
    };

    op io.out[str]["--- Empty Key Test ---\n"];
    op io.out[str]["  put[\"\"=42] ok\n"];
    op io.out[str]["  get[\"\"]="];
    op io.out[int][v1];
    op io.out[str][" (expected 42)\n"];
    op io.out[str]["  put[key=99] ok\n"];
    op io.out[str]["  get[key]="];
    op io.out[int][v2];
    op io.out[str][" (expected 99)\n"];
    op io.out[str]["  get[\"\"] still="];
    op io.out[int][v3];
    op io.out[str][" (expected 42)\n"];
    op io.out[str]["  contains[empty]="];
    op io.out[int][c1];
    op io.out[str][" (expected 1)\n"];
    op io.out[str]["All empty key tests passed.\n"];
}
