// ═════════════════════════════════════════════════════════════════════════════
// test_hash_map_collision.sig — All keys colliding into same bucket
//
// Strategy: DJB2 starting h=5381. For h*33+byte, bucket=(h%8)+1.
// Bucket 1 requires hash % 8 == 0. For DJB2:
//   h1 = 5381*33 + first_byte → need first_byte % 8 == 3 (since 5381%8=5, 33%8=1, 5+3=8≡0)
//   After h1 % 8 == 0, each subsequent byte must be % 8 == 0 (h*33 ≡ 0 + b ≡ 0)
// Keys: first byte 'c' (99%8=3), second byte in {0,8,@,H,P,X,`,h,p,x} (all %8=0)
// All 10 keys: "c0","c8","c@","cH","cP","cX","c`","ch","cp","cx"
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: --- Collision Test ---\n  inserted 10 keys into bucket 1, chain len=10\n  all 10 keys verified (values 100..109)\n  other 7 buckets: empty\n  update c0->999: get=999\nAll collision tests passed.\n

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

// Key layout: each key is 2 bytes at 4-byte offsets
// 0:  c0  (99,48)   4:  c8  (99,56)    8:  c@  (99,64)
// 12: cH  (99,72)   16: cP  (99,80)    20: cX  (99,88)
// 24: c`  (99,96)   28: ch  (99,104)   32: cp  (99,112)
// 36: cx  (99,120)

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

declare func[get_chain_len(slot)] return[num] {
    mut expr[e] = buckets[slot];
    mut expr[count] = 0;
    limit[][e != 0][] {
        op set[count] = count + 1;
        op set[e] = entries[e + 3];
    }
    count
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

// ═════════════════════════════════════════════════════════════════════════════
// main
// ═════════════════════════════════════════════════════════════════════════════
declare func[main()] return[void] {
    // Setup 10 keys, each 2 bytes at 4-byte offsets
    // All start with 'c' (99), second byte from {0,8,@,H,P,X,`,h,p,x}
    op set[deref[addr[key_buf] + 0]]  = 99;   // c — key 0: c0
    op set[deref[addr[key_buf] + 1]]  = 48;   // 0
    op set[deref[addr[key_buf] + 4]]  = 99;   // c — key 1: c8
    op set[deref[addr[key_buf] + 5]]  = 56;   // 8
    op set[deref[addr[key_buf] + 8]]  = 99;   // c — key 2: c@
    op set[deref[addr[key_buf] + 9]]  = 64;   // @
    op set[deref[addr[key_buf] + 12]] = 99;   // c — key 3: cH
    op set[deref[addr[key_buf] + 13]] = 72;   // H
    op set[deref[addr[key_buf] + 16]] = 99;   // c — key 4: cP
    op set[deref[addr[key_buf] + 17]] = 80;   // P
    op set[deref[addr[key_buf] + 20]] = 99;   // c — key 5: cX
    op set[deref[addr[key_buf] + 21]] = 88;   // X
    op set[deref[addr[key_buf] + 24]] = 99;   // c — key 6: c`
    op set[deref[addr[key_buf] + 25]] = 96;   // `
    op set[deref[addr[key_buf] + 28]] = 99;   // c — key 7: ch
    op set[deref[addr[key_buf] + 29]] = 104;  // h
    op set[deref[addr[key_buf] + 32]] = 99;   // c — key 8: cp
    op set[deref[addr[key_buf] + 33]] = 112;  // p
    op set[deref[addr[key_buf] + 36]] = 99;   // c — key 9: cx
    op set[deref[addr[key_buf] + 37]] = 120;  // x

    eval init[];

    op io.out[str]["--- Collision Test ---\n"];

    // Insert 10 keys — all should go to bucket 1
    mut expr[i] = 0;
    limit[][i < 10][] {
        eval put[addr[key_buf] + i*4, 2, 100 + i];
        op set[i] = i + 1;
    }

    // Verify chain length in bucket 1
    expr[clen] = get_chain_len[1];
    op io.out[str]["  inserted 10 keys into bucket 1, chain len="];
    op io.out[int][clen];
    op io.out[str]["\n"];

    if[clen != 10] {
        op io.out[str]["FAIL: expected chain length 10, got "];
        op io.out[int][clen];
        op io.out[str]["\n"];
        halt;
    };

    // Verify all 10 keys retrievable with correct values
    op set[i] = 0;
    limit[][i < 10][] {
        expr[v] = get[addr[key_buf] + i*4, 2];
        expr[expected] = 100 + i;
        if[v != expected] {
            op io.out[str]["FAIL: key "];
            op io.out[int][i];
            op io.out[str][" = "];
            op io.out[int][v];
            op io.out[str][" (expected "];
            op io.out[int][expected];
            op io.out[str][")\n"];
            halt;
        };
        op set[i] = i + 1;
    }

    // Verify contains for all 10
    op set[i] = 0;
    limit[][i < 10][] {
        expr[c] = contains[addr[key_buf] + i*4, 2];
        if[c != 1] {
            op io.out[str]["FAIL: contains["];
            op io.out[int][i];
            op io.out[str]["] = 0\n"];
            halt;
        };
        op set[i] = i + 1;
    }

    // Verify other buckets are empty
    op set[i] = 2;
    limit[][i <= BUCKET_COUNT][] {
        expr[other_len] = get_chain_len[i];
        if[other_len != 0] {
            op io.out[str]["FAIL: bucket "];
            op io.out[int][i];
            op io.out[str][" has "];
            op io.out[int][other_len];
            op io.out[str][" entries (expected 0)\n"];
            halt;
        };
        op set[i] = i + 1;
    }

    // Update one of the colliding keys
    eval put[addr[key_buf], 2, 999];  // update "c0" -> 999
    expr[v0] = get[addr[key_buf], 2];
    if[v0 != 999] {
        op io.out[str]["FAIL: update c0 = "];
        op io.out[int][v0];
        op io.out[str][" (expected 999)\n"];
        halt;
    };

    op io.out[str]["  all 10 keys verified (values 100..109)\n"];
    op io.out[str]["  other 7 buckets: empty\n"];
    op io.out[str]["  update c0->999: get="];
    op io.out[int][v0];
    op io.out[str]["\n"];
    op io.out[str]["All collision tests passed.\n"];
}
