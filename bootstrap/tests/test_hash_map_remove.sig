// ═════════════════════════════════════════════════════════════════════════════
// test_hash_map_remove.sig — Delete/remove operation for hash_map
//
// Tests:
//   1. insert multiple keys, then remove one
//   2. verify removed key returns 0 on get
//   3. verify other keys still accessible after remove
//   4. remove a non-existent key (should return 0)
//   5. remove the head of a chain
//   6. remove the tail of a chain
//   7. remove middle of a chain
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: --- Remove Test ---\n  insert aa=10, bb=20, cc=30\n  get[aa]=10 get[bb]=20 get[cc]=30\n  remove[bb]=20 (expected 20)\n  get[bb] after remove=0 (expected 0)\n  contains[bb]=0 (expected 0)\n  get[aa]=10 get[cc]=30 (both intact)\n  remove[nonexistent(dd)]=0 (expected 0)\n  chain tests: head/dd->40 mid/ee->50 tail/ff->60\n  remove[head/dd]=40 (expected 40)\n  get[dd] after=0 (expected 0)\n  get[ee]=50 (expected 50)\n  get[ff]=60 (expected 60)\n  remove[tail/ff]=60 (expected 60)\n  remove[mid/ee]=50 (expected 50)\nAll remove tests passed.\n

use[std.io];

// ─── Layout constants ──────────────────────────────────────────────────────────
const[int][BUCKET_COUNT]  = 8;
const[int][ENTRY_QW]      = 4;
const[int][MAX_ENTRIES]   = 32;
const[int][MAX_KEY_BYTES] = 256;

// ─── Global state ──────────────────────────────────────────────────────────────
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_KEY_BYTES];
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

declare func[bucket_idx(hval)] return[num] {
    hval % BUCKET_COUNT + 1
}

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

declare func[init()] return[void] {
    op set[entries[0]] = 2;
    op set[entries[1]] = 0;
    mut expr[i] = 1;
    limit[][i <= BUCKET_COUNT][] {
        op set[buckets[i]] = 0;
        op set[i] = i + 1;
    }
}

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

// ─── remove(kp, klen) — delete entry, return old value (0 if not found) ──────
declare func[remove(kp, klen)] return[num] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval];
    mut expr[prev] = 0;
    mut expr[e] = buckets[slot];
    mut expr[found] = 0;
    mut expr[old_val] = 0;
    limit[][found == 0][] {
        if[e == 0] {
            op set[found] = 1;
        } else {
            expr[ekp] = entries[e];
            expr[elen] = entries[e + 1];
            expr[eq] = key_eq[kp, klen, ekp, elen];
            if[eq == 1] {
                op set[old_val] = entries[e + 2];
                // Unlink: prev.next = e.next (or bucket head)
                if[prev == 0] {
                    op set[buckets[slot]] = entries[e + 3];
                } else {
                    op set[entries[prev + 3]] = entries[e + 3];
                };
                op set[found] = 1;
            } else {
                op set[prev] = e;
                op set[e] = entries[e + 3];
            };
        };
    }
    old_val
}

// ─── get_chain_len(slot) — count entries in a bucket chain ──────────────────
declare func[get_chain_len(slot)] return[num] {
    mut expr[e] = buckets[slot];
    mut expr[count] = 0;
    limit[][e != 0][] {
        op set[count] = count + 1;
        op set[e] = entries[e + 3];
    }
    count
}

// ═════════════════════════════════════════════════════════════════════════════
// main
// ═════════════════════════════════════════════════════════════════════════════
declare func[main()] return[void] {
    // Setup keys: "aa" at 0, "bb" at 4, "cc" at 8
    op set[deref[addr[key_buf] + 0]] = 97;   // a
    op set[deref[addr[key_buf] + 1]] = 97;   // a
    op set[deref[addr[key_buf] + 4]] = 98;   // b
    op set[deref[addr[key_buf] + 5]] = 98;   // b
    op set[deref[addr[key_buf] + 8]] = 99;   // c
    op set[deref[addr[key_buf] + 9]] = 99;   // c

    // Extra keys for chain position tests
    // "dd" at 12, "ee" at 16, "ff" at 20 (all in same bucket)
    op set[deref[addr[key_buf] + 12]] = 100;  // d
    op set[deref[addr[key_buf] + 13]] = 100;  // d
    op set[deref[addr[key_buf] + 16]] = 101;  // e
    op set[deref[addr[key_buf] + 17]] = 101;  // e
    op set[deref[addr[key_buf] + 20]] = 102;  // f
    op set[deref[addr[key_buf] + 21]] = 102;  // f

    eval init[];

    op io.out[str]["--- Remove Test ---\n"];

    // ── Basic: insert 3, remove 1 ──────────────────────────────────────
    eval put[addr[key_buf], 2, 10];       // aa -> 10
    eval put[addr[key_buf] + 4, 2, 20];   // bb -> 20
    eval put[addr[key_buf] + 8, 2, 30];   // cc -> 30

    expr[v_aa] = get[addr[key_buf], 2];
    expr[v_bb] = get[addr[key_buf] + 4, 2];
    expr[v_cc] = get[addr[key_buf] + 8, 2];

    // Remove bb
    expr[r_bb] = remove[addr[key_buf] + 4, 2];  // should return 20

    // Verify bb is gone
    expr[v_bb2] = get[addr[key_buf] + 4, 2];    // should return 0
    expr[c_bb] = contains[addr[key_buf] + 4, 2];  // should return 0

    // Verify aa and cc still accessible
    expr[v_aa2] = get[addr[key_buf], 2];
    expr[v_cc2] = get[addr[key_buf] + 8, 2];

    op io.out[str]["  insert aa=10, bb=20, cc=30\n"];
    op io.out[str]["  get[aa]="]; op io.out[int][v_aa];
    op io.out[str][" get[bb]="]; op io.out[int][v_bb];
    op io.out[str][" get[cc]="]; op io.out[int][v_cc]; op io.out[str]["\n"];
    op io.out[str]["  remove[bb]="]; op io.out[int][r_bb];
    op io.out[str][" (expected 20)\n"];
    op io.out[str]["  get[bb] after remove="]; op io.out[int][v_bb2];
    op io.out[str][" (expected 0)\n"];
    op io.out[str]["  contains[bb]="]; op io.out[int][c_bb];
    op io.out[str][" (expected 0)\n"];
    op io.out[str]["  get[aa]="]; op io.out[int][v_aa2];
    op io.out[str][" get[cc]="]; op io.out[int][v_cc2];
    op io.out[str][" (both intact)\n"];

    // Verify assertions
    if[v_aa != 10] { op io.out[str]["FAIL: aa\n"]; halt; };
    if[v_bb != 20] { op io.out[str]["FAIL: bb initial\n"]; halt; };
    if[v_cc != 30] { op io.out[str]["FAIL: cc\n"]; halt; };
    if[r_bb != 20] { op io.out[str]["FAIL: remove[bb] return\n"]; halt; };
    if[v_bb2 != 0] { op io.out[str]["FAIL: get[bb] after remove\n"]; halt; };
    if[c_bb != 0]  { op io.out[str]["FAIL: contains[bb] after remove\n"]; halt; };
    if[v_aa2 != 10] { op io.out[str]["FAIL: aa after remove\n"]; halt; };
    if[v_cc2 != 30] { op io.out[str]["FAIL: cc after remove\n"]; halt; };

    // ── Remove non-existent key ─────────────────────────────────────────
    expr[r_none] = remove[addr[key_buf] + 12, 2];  // "dd" not inserted

    op io.out[str]["  remove[nonexistent(dd)]="]; op io.out[int][r_none];
    op io.out[str][" (expected 0)\n"];

    if[r_none != 0] { op io.out[str]["FAIL: remove nonexistent\n"]; halt; };

    // ── Remove head of a chain ──────────────────────────────────────────
    // Insert dd, ee, ff in same bucket (they all hash to same bucket)
    eval put[addr[key_buf] + 12, 2, 40];  // dd -> 40  (head)
    eval put[addr[key_buf] + 16, 2, 50];  // ee -> 50  (middle)
    eval put[addr[key_buf] + 20, 2, 60];  // ff -> 60  (tail)

    expr[clen_before] = get_chain_len[bucket_idx[hash[addr[key_buf] + 12, 2]]];

    // Remove head (dd)
    expr[r_dd] = remove[addr[key_buf] + 12, 2];  // should return 40

    // Verify ee and ff still accessible
    expr[v_ee] = get[addr[key_buf] + 16, 2];
    expr[v_ff] = get[addr[key_buf] + 20, 2];
    expr[v_dd] = get[addr[key_buf] + 12, 2];  // should be 0

    // Remove tail (ff)
    expr[r_ff] = remove[addr[key_buf] + 20, 2];  // should return 60

    // Remove middle (ee)
    expr[r_ee] = remove[addr[key_buf] + 16, 2];  // should return 50

    op io.out[str]["  chain tests: head/dd->40 mid/ee->50 tail/ff->60\n"];
    op io.out[str]["  remove[head/dd]="]; op io.out[int][r_dd];
    op io.out[str][" (expected 40)\n"];
    op io.out[str]["  get[dd] after="]; op io.out[int][v_dd];
    op io.out[str][" (expected 0)\n"];
    op io.out[str]["  get[ee]="]; op io.out[int][v_ee];
    op io.out[str][" (expected 50)\n"];
    op io.out[str]["  get[ff]="]; op io.out[int][v_ff];
    op io.out[str][" (expected 60)\n"];
    op io.out[str]["  remove[tail/ff]="]; op io.out[int][r_ff];
    op io.out[str][" (expected 60)\n"];
    op io.out[str]["  remove[mid/ee]="]; op io.out[int][r_ee];
    op io.out[str][" (expected 50)\n"];

    if[r_dd != 40] { op io.out[str]["FAIL: remove head return\n"]; halt; };
    if[v_dd != 0]  { op io.out[str]["FAIL: get head after remove\n"]; halt; };
    if[v_ee != 50] { op io.out[str]["FAIL: get mid after head remove\n"]; halt; };
    if[v_ff != 60] { op io.out[str]["FAIL: get tail after head remove\n"]; halt; };
    if[r_ff != 60] { op io.out[str]["FAIL: remove tail return\n"]; halt; };
    if[r_ee != 50] { op io.out[str]["FAIL: remove mid return\n"]; halt; };

    op io.out[str]["All remove tests passed.\n"];
}
