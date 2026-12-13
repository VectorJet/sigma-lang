/*
 * std/collections/tree — an ordered map (libsig collections): an AVL tree,
 * generic over key and value, parameterised by an allocator and a comparison
 * function pointer. put, remove and lookup are O(log n); iteration is in key
 * order. Nodes are allocated one by one from the allocator and freed on
 * remove / deinit.
 *
 *   use[tree_i64 from std::collections::tree];
 *   mut t = tree_i64[i64][a];
 *   eval t.put[5, 50];  t.get_or[5, 0];  t.remove[5];  t.deinit[];
 *
 *   mut n = t.first_node[];                 // smallest key, or 0
 *   limit[n != 0] { ...t.node_key[n]...; set n = t.next_node[t.node_key[n]]; };
 *
 * cmp_fn[a, b] returns <0, 0, >0. Node addresses stay valid until that node
 * is removed; value pointers likewise. Node layout:
 *   [left][right][height][key ... padded to 8][value ... padded to 8]
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::core::strings];
use[std::alloc::allocator];
use[addr_of from std::core::memory];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];

const O_LEFT: i64   = 0;
const O_RIGHT: i64  = 8;
const O_HEIGHT: i64 = 16;
const O_KEY: i64    = 24;

// unsafe: integer address parameter 'at' has no typed provenance
private isolated @unsafe func rd[at: i64] return[i64] {
    return deref[raw_at[at], i64];
}

// unsafe: integer address parameter 'at' has no typed provenance
private isolated @unsafe func wr[at: i64, v: i64] {
    set deref[raw_at[at], i64] = v;
}

func round8[n: i64] return[i64] {
    return (n + 7) & (0 - 8);
}

func cmp_i64[a: i64, b: i64] return[i64] {
    if[a < b] {
        return 0 - 1;
    };
    if[a > b] {
        return 1;
    };
    return 0;
}

func cmp_str[a: str, b: str] return[i64] {
    return strings::compare[a, b];
}

store tree[K, V] {
    mut alloc:    allocator::allocator;
    mut cmp_fn:   func[K, K] return[i64];
    mut root:     i64;
    mut len:      i64;
    mut failed:   bool; // scratch: an allocation failed during put
    mut replaced: bool; // scratch: put found the key
    mut found:    bool; // scratch: remove found the key
    mut minnode:  i64;  // scratch: the node detach_min took out

    op count[self: tree[K, V]] return[i64] {
        return self.len;
    }

    op is_empty[self: tree[K, V]] return[bool] {
        return self.len == 0;
    }

    // where a node's value starts, and the node's size
    op value_off[self: tree[K, V]] return[i64] {
        return O_KEY + round8[sizeof(K) as i64];
    }

    op node_size[self: tree[K, V]] return[i64] {
        return self.value_off[] + round8[sizeof(V) as i64];
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op height_of[self: tree[K, V], n: i64] return[i64] {
        if[n == 0] {
            return 0;
        };
        return rd[n + O_HEIGHT];
    }

    // 0 for an empty tree, else the height of the root (≈ log2 n; for tests)
    op height[self: tree[K, V]] return[i64] {
        @unsafe {
            return self.height_of[self.root];
        };
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op fix_height[self: tree[K, V], n: i64] {
        mut hl  = self.height_of[rd[n + O_LEFT]];
        expr hr = self.height_of[rd[n + O_RIGHT]];
        if[hr > hl] {
            set hl = hr;
        };
        wr[n + O_HEIGHT, hl + 1];
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op rot_right[self: tree[K, V], n: i64] return[i64] {
        expr l = rd[n + O_LEFT];
        wr[n + O_LEFT, rd[l + O_RIGHT]];
        wr[l + O_RIGHT, n];
        self.fix_height[n];
        self.fix_height[l];
        return l;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op rot_left[self: tree[K, V], n: i64] return[i64] {
        expr r = rd[n + O_RIGHT];
        wr[n + O_RIGHT, rd[r + O_LEFT]];
        wr[r + O_LEFT, n];
        self.fix_height[n];
        self.fix_height[r];
        return r;
    }

    // restore the AVL invariant at n; the new subtree root
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op rebalance[self: tree[K, V], n: i64] return[i64] {
        self.fix_height[n];
        expr bal = self.height_of[rd[n + O_LEFT]] - self.height_of[rd[n + O_RIGHT]];
        if[bal > 1] {
            expr l = rd[n + O_LEFT];
            if[self.height_of[rd[l + O_LEFT]] < self.height_of[rd[l + O_RIGHT]]] {
                wr[n + O_LEFT, self.rot_left[l]];
            };
            return self.rot_right[n];
        };
        if[bal < 0 - 1] {
            expr r = rd[n + O_RIGHT];
            if[self.height_of[rd[r + O_RIGHT]] < self.height_of[rd[r + O_LEFT]]] {
                wr[n + O_RIGHT, self.rot_right[r]];
            };
            return self.rot_left[n];
        };
        return n;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op node_key[self: tree[K, V], n: i64] return[K] {
        return deref[ptr_at[K][n + O_KEY]];
    }

    // insert below n; the new root of that subtree
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op insert_at[self: tree[K, V], n: i64, k: K, v: V] return[i64] {
        if[n == 0] {
            match self.alloc.alloc_addr[self.node_size[], 16] {
                Ok[nn] => {
                    wr[nn + O_LEFT, 0];
                    wr[nn + O_RIGHT, 0];
                    wr[nn + O_HEIGHT, 1];
                    bytes::copy[nn + O_KEY, addr_of[addr[k]], sizeof(K) as i64];
                    bytes::copy[nn + self.value_off[], addr_of[addr[v]], sizeof(V) as i64];
                    set self.len += 1;
                    return nn;
                },
                Err[e] => {
                    set self.failed = true;
                    return 0;
                },
            };
        };
        expr c = self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]];
        if[c < 0] {
            wr[n + O_LEFT, self.insert_at[rd[n + O_LEFT], k, v]];
        } elif[c > 0] {
            wr[n + O_RIGHT, self.insert_at[rd[n + O_RIGHT], k, v]];
        } else {
            bytes::copy[n + self.value_off[], addr_of[addr[v]], sizeof(V) as i64];
            set self.replaced = true;
            return n;
        };
        return self.rebalance[n];
    }

    // insert or replace; true when the key was already present
    op put[self: tree[K, V], k: K, v: V] return[bool!errors::CoreError] {
        @unsafe {
            set self.failed   = false;
            set self.replaced = false;
            set self.root     = self.insert_at[self.root, k, v];
            if[self.failed] {
                return Err[errors::CoreError.OutOfMemory];
            };
            return Ok[self.replaced];
        };
    }

    // the node holding k, or 0
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op find[self: tree[K, V], k: K] return[i64] {
        mut n = self.root;
        limit[n != 0] {
            expr c = self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]];
            if[c == 0] {
                return n;
            };
            if[c < 0] {
                set n = rd[n + O_LEFT];
            } else {
                set n = rd[n + O_RIGHT];
            };
        };
        return 0;
    }

    op contains[self: tree[K, V], k: K] return[bool] {
        @unsafe {
            return self.find[k] != 0;
        };
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op get_ptr[self: tree[K, V], k: K] return[i64] {
        expr n = self.find[k];
        if[n == 0] {
            return 0;
        };
        return n + self.value_off[];
    }

    op get_or[self: tree[K, V], k: K, default: V] return[V] {
        @unsafe {
            expr n = self.find[k];
            if[n == 0] {
                return default;
            };
            return deref[ptr_at[V][n + self.value_off[]]];
        };
    }

    // remove the minimum of the subtree at n: the new subtree root; the
    // detached node is left in minnode
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op detach_min[self: tree[K, V], n: i64] return[i64] {
        expr l = rd[n + O_LEFT];
        if[l == 0] {
            set self.minnode = n;
            return rd[n + O_RIGHT];
        };
        wr[n + O_LEFT, self.detach_min[l]];
        return self.rebalance[n];
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op remove_at[self: tree[K, V], n: i64, k: K] return[i64] {
        if[n == 0] {
            return 0;
        };
        expr c = self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]];
        if[c < 0] {
            wr[n + O_LEFT, self.remove_at[rd[n + O_LEFT], k]];
            return self.rebalance[n];
        };
        if[c > 0] {
            wr[n + O_RIGHT, self.remove_at[rd[n + O_RIGHT], k]];
            return self.rebalance[n];
        };
        set self.found = true;
        set self.len -= 1;
        expr l = rd[n + O_LEFT];
        expr r = rd[n + O_RIGHT];
        self.alloc.free_addr[n, self.node_size[], 16];
        if[l == 0] {
            return r;
        };
        if[r == 0] {
            return l;
        };
        expr nr = self.detach_min[r];
        expr m  = self.minnode;
        wr[m + O_LEFT, l];
        wr[m + O_RIGHT, nr];
        return self.rebalance[m];
    }

    // remove k; true when it was present
    op remove[self: tree[K, V], k: K] return[bool] {
        @unsafe {
            set self.found = false;
            set self.root  = self.remove_at[self.root, k];
            return self.found;
        };
    }

    // ---- ordered access -------------------------------------------------------------------

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op first_node[self: tree[K, V]] return[i64] {
        mut n = self.root;
        if[n == 0] {
            return 0;
        };
        limit[rd[n + O_LEFT] != 0] {
            set n = rd[n + O_LEFT];
        };
        return n;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op last_node[self: tree[K, V]] return[i64] {
        mut n = self.root;
        if[n == 0] {
            return 0;
        };
        limit[rd[n + O_RIGHT] != 0] {
            set n = rd[n + O_RIGHT];
        };
        return n;
    }

    // the node with the smallest key greater than k (k need not be present), or 0
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op next_node[self: tree[K, V], k: K] return[i64] {
        mut n         = self.root;
        mut best: i64 = 0;
        limit[n != 0] {
            if[self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]] < 0] {
                set best = n;
                set n    = rd[n + O_LEFT];
            } else {
                set n = rd[n + O_RIGHT];
            };
        };
        return best;
    }

    // the node with the largest key less than k, or 0
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op prev_node[self: tree[K, V], k: K] return[i64] {
        mut n         = self.root;
        mut best: i64 = 0;
        limit[n != 0] {
            if[self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]] > 0] {
                set best = n;
                set n    = rd[n + O_RIGHT];
            } else {
                set n = rd[n + O_LEFT];
            };
        };
        return best;
    }

    // the node with the smallest key >= k, or 0
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op ceil_node[self: tree[K, V], k: K] return[i64] {
        mut n         = self.root;
        mut best: i64 = 0;
        limit[n != 0] {
            expr c = self.cmp_fn[k, deref[ptr_at[K][n + O_KEY]]];
            if[c == 0] {
                return n;
            };
            if[c < 0] {
                set best = n;
                set n    = rd[n + O_LEFT];
            } else {
                set n = rd[n + O_RIGHT];
            };
        };
        return best;
    }

    // free the subtree at n
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op free_at[self: tree[K, V], n: i64] {
        if[n == 0] {
            return;
        };
        self.free_at[rd[n + O_LEFT]];
        self.free_at[rd[n + O_RIGHT]];
        self.alloc.free_addr[n, self.node_size[], 16];
    }

    // ---- ordered access by key: no node handles ---------------------------------------------

    // the value stored under k
    op get[self: tree[K, V], k: K] return[V!errors::CoreError] {
        @unsafe {
            expr n = self.find[k];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[deref[ptr_at[V][n + self.value_off[]]]];
        };
    }

    // the smallest key
    op min_key[self: tree[K, V]] return[K!errors::CoreError] {
        @unsafe {
            expr n = self.first_node[];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[self.node_key[n]];
        };
    }

    // the largest key
    op max_key[self: tree[K, V]] return[K!errors::CoreError] {
        @unsafe {
            expr n = self.last_node[];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[self.node_key[n]];
        };
    }

    // the smallest key greater than k (k need not be present)
    op next_key[self: tree[K, V], k: K] return[K!errors::CoreError] {
        @unsafe {
            expr n = self.next_node[k];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[self.node_key[n]];
        };
    }

    // the largest key less than k
    op prev_key[self: tree[K, V], k: K] return[K!errors::CoreError] {
        @unsafe {
            expr n = self.prev_node[k];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[self.node_key[n]];
        };
    }

    // the smallest key greater than or equal to k
    op ceil_key[self: tree[K, V], k: K] return[K!errors::CoreError] {
        @unsafe {
            expr n = self.ceil_node[k];
            if[n == 0] {
                return Err[errors::CoreError.NotFound];
            };
            return Ok[self.node_key[n]];
        };
    }

    op clear[self: tree[K, V]] {
        @unsafe {
            self.free_at[self.root];
            set self.root = 0;
            set self.len  = 0;
        };
    }

    op deinit[self: tree[K, V]] {
        @unsafe {
            self.clear[];
        };
    }
}

func tree_new[K, V][a: allocator::allocator, cmp_fn: func[K, K] return[i64]] return[tree[K, V]] {
    return tree[K, V][
        alloc = a,
        cmp_fn = cmp_fn,
        root = 0,
        len = 0,
        failed = false,
        replaced = false,
        found = false,
        minnode = 0,
    ];
}

func tree_i64[V][a: allocator::allocator] return[tree[i64, V]] {
    return tree[i64, V][
        alloc = a,
        cmp_fn = cmp_i64,
        root = 0,
        len = 0,
        failed = false,
        replaced = false,
        found = false,
        minnode = 0,
    ];
}

func tree_str[V][a: allocator::allocator] return[tree[str, V]] {
    return tree[str, V][
        alloc = a,
        cmp_fn = cmp_str,
        root = 0,
        len = 0,
        failed = false,
        replaced = false,
        found = false,
        minnode = 0,
    ];
}
