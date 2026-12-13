/*
 * std/fmt/named — named argument entries for `{name}` replacement fields.
 *
 * Names are stored as FNV-1a hashes so a NamedArg never retains a borrowed str
 * pointer. Values remain type-erased `any` views and the containing argument
 * slice must outlive format_to_named, just like the positional slice.
 */

mode[functional];

use[std::core::strings];

store NamedArg {
    mut key:          u64;
    mut item_type:    i64;
    mut item_address: i64;

    op key_hash[self: NamedArg] return[u64] { return self.key; }
    op type_id[self: NamedArg] return[i64] { return self.item_type; }
    op address[self: NamedArg] return[i64] { return self.item_address; }
}

private @unsafe func any_id[v: noescape any] return[i64] {
    return deref[bitcast[addr[v] as rawptr, ptr[i64]]];
}

private @unsafe func any_address[v: noescape any] return[i64] {
    return bitcast[deref[bitcast[bitcast[addr[v] as rawptr, i64] + 8, rawptr], rawptr], i64];
}

// unsafe: the erased integer address is borrowed; the original value must outlive the NamedArg slice and every formatting call that uses it.
@unsafe func named_arg[name: str, item: noescape any] return[NamedArg] {
    return NamedArg[key = strings::hash[name], item_type = any_id[item], item_address = any_address[item]];
}
