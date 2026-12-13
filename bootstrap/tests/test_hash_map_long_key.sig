// ═════════════════════════════════════════════════════════════════════════════
// test_hash_map_long_key.sig — Very long keys test for hash_map
//
// Tests:
//   1. put a 120-character key, then get it back
//   2. put a short key alongside, verify both work
//   3. contains check on long key
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: --- Long Key Test ---\n  long key (120 chars) put=777 get=777 ok\n  short key put=42 get=42 ok\n  contains[long]=1 ok\n  update to 999 get=999 ok\nAll long key tests passed.\n

use[std.io];

// ─── Layout constants ──────────────────────────────────────────────────────────
const[int][BUCKET_COUNT]  = 8;
const[int][ENTRY_QW]      = 4;
const[int][MAX_ENTRIES]   = 32;
const[int][MAX_KEY_BYTES] = 512;

// ─── Global state ──────────────────────────────────────────────────────────────
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_KEY_BYTES];
vec[byte][key_buf] size[256];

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

// ─── buf_write helper: write a known pattern into key_buf at offset ────────────
// Writes characters 'A'..'Z' repeating, with a given length.
declare func[fill_buf(offset, len)] return[void] {
    mut expr[i] = 0;
    limit[][i < len][] {
        op set[deref[addr[key_buf] + offset + i]] = 65 + (i % 26);  // 'A' + (i mod 26)
        op set[i] = i + 1;
    }
}

// ═════════════════════════════════════════════════════════════════════════════
// main
// ═════════════════════════════════════════════════════════════════════════════
declare func[main()] return[void] {
    // Create a 120-character long key at offset 0
    eval fill_buf[0, 120];

    // Create a short key at offset 200: "short"
    op set[deref[addr[key_buf] + 200]] = 115;  // s
    op set[deref[addr[key_buf] + 201]] = 104;  // h
    op set[deref[addr[key_buf] + 202]] = 111;  // o
    op set[deref[addr[key_buf] + 203]] = 114;  // r
    op set[deref[addr[key_buf] + 204]] = 116;  // t

    eval init[];

    // 1. Insert with 120-char key
    eval put[addr[key_buf], 120, 777];
    expr[v1] = get[addr[key_buf], 120];
    if[v1 != 777] {
        op io.out[str]["FAIL: long key get = "];
        op io.out[int][v1];
        op io.out[str][" (expected 777)\n"];
        halt;
    };

    // 2. Short key alongside
    eval put[addr[key_buf] + 200, 5, 42];
    expr[v2] = get[addr[key_buf] + 200, 5];
    if[v2 != 42] {
        op io.out[str]["FAIL: short key after long key = "];
        op io.out[int][v2];
        op io.out[str][" (expected 42)\n"];
        halt;
    };

    // 3. Contains check
    expr[c1] = contains[addr[key_buf], 120];
    if[c1 != 1] {
        op io.out[str]["FAIL: contains[long] = 0\n"];
        halt;
    };

    // 4. Update long key
    eval put[addr[key_buf], 120, 999];
    expr[v3] = get[addr[key_buf], 120];
    if[v3 != 999] {
        op io.out[str]["FAIL: long key update = "];
        op io.out[int][v3];
        op io.out[str][" (expected 999)\n"];
        halt;
    };

    op io.out[str]["--- Long Key Test ---\n"];
    op io.out[str]["  long key (120 chars) put=777 get="];
    op io.out[int][v1];
    op io.out[str][" ok\n"];
    op io.out[str]["  short key put=42 get="];
    op io.out[int][v2];
    op io.out[str][" ok\n"];
    op io.out[str]["  contains[long]="];
    op io.out[int][c1];
    op io.out[str][" ok\n"];
    op io.out[str]["  update to 999 get="];
    op io.out[int][v3];
    op io.out[str][" ok\n"];
    op io.out[str]["All long key tests passed.\n"];
}
