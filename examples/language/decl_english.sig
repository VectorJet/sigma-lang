/*
 * examples/language/decl_english.sig — declarations written in English (book 23.22).
 *
 * A small stock list. Everything inside @decl is English, read by sigdecl's
 * grammar, the same words `sigc decl explain` writes:
 *
 *   1. a store, a type alias and a constant, each declared by a sentence
 *   2. a user type named by its @zork noun ("an item", "items")
 *   3. adjectives (Inform's Definition:) that become pure is_* functions
 *   4. a function spec in a block, and one right above its function: when
 *      the code drifts from the sentence, the compiler says so (S112)
 *   5. a precondition in English: the same as pre[...]
 *   6. phrases (a @zork frame with {slots}) and Gherkin scenarios over
 *      them: `sigc --test examples/language/decl_english.sig` runs them
 */
use[std::io];

// ── 1 + 2. the shapes ───────────────────────────────────────────────────
@zork noun["Item", "item", "a line of the stock list"];

@decl {
    Item is a store with 2 fields, code (a signed 64-bit integer) and count (a signed 64-bit integer).
    Stock is another name for a slice of items.
    LOW is a constant: a signed 64-bit integer equal to 3, known at compile time.

    // 4. a spec: `total` below must say the same thing
    total is a pure function that takes s (a Stock value), and returns a signed 64-bit integer.
}

// ── 3. adjectives ───────────────────────────────────────────────────────
@decl {
    a number is even rather than odd if it mod 2 is 0.
    an Item is scarce if its count is less than LOW.
    an Item is gone if its count is 0.
}

pure func total[s: Stock] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until s.len] {
        set n += s[i].count;
    };
    return n;
}

// 4. the spec right above the function; the name can be left out
@decl "a pure function that takes a (a signed 64-bit integer) and b (a signed 64-bit integer), and returns a signed 64-bit integer"
pure func restock[a: i64, b: i64] return[i64] {
    return a + b;
}

// ── 5. a precondition in English ────────────────────────────────────────
@decl "n is positive and n is even"
func pairs[n: i64] return[i64] {
    return n / 2;
}

// ── 6. phrases and scenarios ────────────────────────────────────────────
@zork frame["an item with {n} left"]
func item_with[n: i64] return[Item] {
    return Item[code = 9, count = n];
}

@zork frame["{k} more arrive"]
func arrive[it: Item, k: i64] return[Item] {
    return Item[code = it.code, count = it.count + k];
}

@zork frame["the item is used up"]
pure func used_up[it: Item] return[bool] {
    return is_gone[it];
}

@decl test {
    Scenario: a delivery ends a shortage
        Given an item with 0 left
        Then the item is used up
        When 2 more arrive
        Then it is scarce
        But the item is not used up
        When 4 more arrive
        Then its count is 6 and it is not scarce
}

func main[] {
    expr s: Stock = [Item[code = 1, count = 12], Item[code = 2, count = 2], Item[code = 3, count = 0]];
    io::println[["items in stock: ", total[s]]];
    over[i = 0 until s.len] {
        if[is_gone[s[i]]] {
            io::println[["item ", s[i].code, ": gone"]];
        } elif[is_scarce[s[i]]] {
            io::println[["item ", s[i].code, ": scarce, restocked to ", restock[s[i].count, LOW]]];
        } else {
            io::println[["item ", s[i].code, ": ", pairs[s[i].count], " pairs, even: ", is_even[s[i].count]]];
        };
    };
}
