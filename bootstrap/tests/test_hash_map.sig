// ═════════════════════════════════════════════════════════════════════════════
// hash_map.sig — Hash Map with DJB2 Hashing and Chaining
// ═════════════════════════════════════════════════════════════════════════════
//
// A fixed-size hash map using DJB2 (djb2) hash function with separate
// chaining for collision resolution. Supports string keys (byte array +
// explicit length) and integer values.
//
// Entry layout (4 qwords per entry):
//   [key_ptr, key_len, value, next_entry_idx]
//
// Internals:
//   buckets — vec[int], slot 0 unused, slots 1..N hold chain heads
//   entries — vec[int], entry[0] = alloc counter, then 4 qwords per entry
//   kbytes  — vec[byte], key string bytes stored consecutively
//   entries[1] = current offset into kbytes for next key
//
// Usage:
//   eval init[];
//   eval put[addr[key_buf], 5, 42];     // insert "alice" -> 42
//   expr[v] = get[addr[key_buf], 5];    // retrieve -> 42
//   expr[c] = contains[addr[key_buf], 5]; // check -> 1
// ═════════════════════════════════════════════════════════════════════════════
// expect-out-raw: ╔═══════════════════════════════════════╗\n║       Hash Map Test (Sigma)          ║\n╚═══════════════════════════════════════╝\n\n--- Insert ---\n  put[alice]   = 42\n  put[bob]     = 99\n  put[charlie] = 7\n  put[alices]  = 111\n\n--- Retrieve ---\n  get[alice]   = 42\n  get[bob]     = 99\n  get[charlie] = 7\n  get[alices]  = 111\n\n--- Update bob: 99 -> 100 ---\n  get[bob]     = 100\n\n--- Missing key (dave) ---\n  contains[dave] = 0  (0 = not found)\n  get[dave]      = 0  (0 = not found)\n\n--- contains verification ---\n  contains[alice]   = 1  (1 = found)\n  contains[charlie] = 1  (1 = found)\n\n╔═══════════════════════════════════════╗\n║        Hash Map: All tests OK         ║\n╚═══════════════════════════════════════╝\n

use[std.io];

// ─── Layout constants ──────────────────────────────────────────────────────────
const[int][BUCKET_COUNT]  = 8;
const[int][ENTRY_QW]      = 4;     // [key_ptr, key_len, val, next]
const[int][MAX_ENTRIES]   = 32;
const[int][MAX_KEY_BYTES] = 512;

// ─── Global state ──────────────────────────────────────────────────────────────
// Sizes use constant expressions — the parser now evaluates these at compile time.
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_KEY_BYTES];

// Global key buffer — initialized at startup with known test keys.
// Global so addr[key_buf] is stable and can be passed to helper functions.
vec[byte][key_buf] size[64];

// ─── djb2 hash: h = h * 33 + byte  (for each byte of the key) ────────────────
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

// ─── bucket index 1..BUCKET_COUNT from hash ────────────────────────────────────
declare func[bucket_idx(hval)] return[num] {
    hval % BUCKET_COUNT + 1
}

// ─── byte-array equality (returns 1 if equal, 0 if not) ───────────────────────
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

// ─── store_key: copy key into kbytes, return absolute address ─────────────────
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

// ─── init: reset alloc counters and zero buckets ──────────────────────────────
declare func[init()] return[void] {
    op set[entries[0]] = 2;    // entry counter, starts at 2 (slots 0,1 are metadata)
    op set[entries[1]] = 0;    // key byte position
    mut expr[i] = 1;
    limit[][i <= BUCKET_COUNT][] {
        op set[buckets[i]] = 0;
        op set[i] = i + 1;
    }
}

// ─── put(key_ptr, key_len, value) — insert or update ─────────────────────────
declare func[put(kp, klen, val)] return[void] {
    expr[hval] = hash[kp, klen];
    expr[slot] = bucket_idx[hval];

    mut expr[prev] = 0;
    mut expr[e] = buckets[slot];
    mut expr[found] = 0;

    // Walk chain — if key found, update value in place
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

    // If not found (e == 0 means we walked off the chain end), allocate + link new entry
    // Note: `found` is always 1 here (set to exit the loop) — check e instead.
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

// ─── get(key_ptr, key_len) returns value (0 if missing) ───────────────────────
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

// ─── contains(key_ptr, key_len) returns 1 if found, 0 if not ──────────────────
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
// main — test harness
// ═════════════════════════════════════════════════════════════════════════════
//
// ASCII: a=97, b=98, c=99, d=100, e=101, f=102, g=103, h=104, i=105,
//        j=106, k=107, l=108, m=109, n=110, o=111, p=112, r=114, s=115, v=118
// ═════════════════════════════════════════════════════════════════════════════

declare func[main()] return[void] {
    // ── Initialize global key buffer with known strings ────────────────
    // "alice"   at offset 0, len 5
    op set[deref[addr[key_buf] + 0]]  = 97;   // a
    op set[deref[addr[key_buf] + 1]]  = 108;  // l
    op set[deref[addr[key_buf] + 2]]  = 105;  // i
    op set[deref[addr[key_buf] + 3]]  = 99;   // c
    op set[deref[addr[key_buf] + 4]]  = 101;  // e

    // "bob"     at offset 10, len 3
    op set[deref[addr[key_buf] + 10]] = 98;   // b
    op set[deref[addr[key_buf] + 11]] = 111;  // o
    op set[deref[addr[key_buf] + 12]] = 98;   // b

    // "charlie" at offset 20, len 7
    op set[deref[addr[key_buf] + 20]] = 99;   // c
    op set[deref[addr[key_buf] + 21]] = 104;  // h
    op set[deref[addr[key_buf] + 22]] = 97;   // a
    op set[deref[addr[key_buf] + 23]] = 114;  // r
    op set[deref[addr[key_buf] + 24]] = 108;  // l
    op set[deref[addr[key_buf] + 25]] = 105;  // i
    op set[deref[addr[key_buf] + 26]] = 101;  // e

    // "dave"    at offset 30, len 4 (not inserted — missing-key test)
    op set[deref[addr[key_buf] + 30]] = 100;  // d
    op set[deref[addr[key_buf] + 31]] = 97;   // a
    op set[deref[addr[key_buf] + 32]] = 118;  // v
    op set[deref[addr[key_buf] + 33]] = 101;  // e

    // "alices"  at offset 40, len 6 (similar prefix to "alice")
    op set[deref[addr[key_buf] + 40]] = 97;   // a
    op set[deref[addr[key_buf] + 41]] = 108;  // l
    op set[deref[addr[key_buf] + 42]] = 105;  // i
    op set[deref[addr[key_buf] + 43]] = 99;   // c
    op set[deref[addr[key_buf] + 44]] = 101;  // e
    op set[deref[addr[key_buf] + 45]] = 115;  // s

    // ── Initialize ────────────────────────────────────────────────────
    eval init[];

    // Debug: verify entries metadata
    op io.out[str]["╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║       Hash Map Test (Sigma)          ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
    op io.out[str]["\n"];

    // ── Insert ─────────────────────────────────────────────────────────
    op io.out[str]["--- Insert ---\n"];

    eval put[addr[key_buf], 5, 42];
    op io.out[str]["  put[alice]   = 42\n"];

    eval put[addr[key_buf] + 10, 3, 99];
    op io.out[str]["  put[bob]     = 99\n"];

    eval put[addr[key_buf] + 20, 7, 7];
    op io.out[str]["  put[charlie] = 7\n"];

    eval put[addr[key_buf] + 40, 6, 111];
    op io.out[str]["  put[alices]  = 111\n"];

    // ── Retrieve ───────────────────────────────────────────────────────
    op io.out[str]["\n--- Retrieve ---\n"];

    // Inline get to bypass function call and isolate bug


    expr[v_alice] = get[addr[key_buf], 5];
    op io.out[str]["  get[alice]   = "];
    op io.out[int][v_alice];
    op io.out[str]["\n"];

    expr[v_bob] = get[addr[key_buf] + 10, 3];
    op io.out[str]["  get[bob]     = "];
    op io.out[int][v_bob];
    op io.out[str]["\n"];

    expr[v_charlie] = get[addr[key_buf] + 20, 7];
    op io.out[str]["  get[charlie] = "];
    op io.out[int][v_charlie];
    op io.out[str]["\n"];

    expr[v_alices] = get[addr[key_buf] + 40, 6];
    op io.out[str]["  get[alices]  = "];
    op io.out[int][v_alices];
    op io.out[str]["\n"];

    // ── Update ─────────────────────────────────────────────────────────
    op io.out[str]["\n--- Update bob: 99 -> 100 ---\n"];

    eval put[addr[key_buf] + 10, 3, 100];

    expr[v_bob2] = get[addr[key_buf] + 10, 3];
    op io.out[str]["  get[bob]     = "];
    op io.out[int][v_bob2];
    op io.out[str]["\n"];

    // ── Missing key ────────────────────────────────────────────────────
    op io.out[str]["\n--- Missing key (dave) ---\n"];

    expr[c_dave] = contains[addr[key_buf] + 30, 4];
    op io.out[str]["  contains[dave] = "];
    op io.out[int][c_dave];
    op io.out[str]["  (0 = not found)\n"];

    expr[v_dave] = get[addr[key_buf] + 30, 4];
    op io.out[str]["  get[dave]      = "];
    op io.out[int][v_dave];
    op io.out[str]["  (0 = not found)\n"];

    // ── Verify with contains ───────────────────────────────────────────
    op io.out[str]["\n--- contains verification ---\n"];

    expr[c_alice] = contains[addr[key_buf], 5];
    op io.out[str]["  contains[alice]   = "];
    op io.out[int][c_alice];
    op io.out[str]["  (1 = found)\n"];

    expr[c_charlie] = contains[addr[key_buf] + 20, 7];
    op io.out[str]["  contains[charlie] = "];
    op io.out[int][c_charlie];
    op io.out[str]["  (1 = found)\n"];

    // ── Done ───────────────────────────────────────────────────────────
    op io.out[str]["\n╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║        Hash Map: All tests OK         ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
}
