// Test store-scope name mangling with nested blocks inside store op bodies.
// Expr bindings inside limit and pred_arm bodies must get store-prefixed.
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// expect-halt
// expect-out-raw: ZZA\n

use[nested];

store[nested] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    // ─── limit with local var inside loop body ─────────────────────
    // Variables: ch (param) → var_nested_ch
    //            buf (op body local) → var_nested_buf
    //            inner_ptr (limit body local) → var_nested_inner_ptr
    declare op[repeat_ch(ch, count)] {
        expr[buf] = addr[ch];
        limit[i = 0][i < count][i += 1] {
            // inner_ptr is inside limit body — must get store-prefixed
            expr[inner_ptr] = buf;
            eval sys_write[1, inner_ptr, 1];
        }
    };

    // ─── pred_arm with local var inside pred body ──────────────────
    // Variables: x (param) → var_nested_x
    //            tmp (op body local) → var_nested_tmp
    //            val, bp (pred body locals) → var_nested_val, var_nested_bp
    declare op[conditional_write(x)] {
        expr[tmp] = x;
        pred[bool][tmp > 0] -> {
            // val and bp are inside pred arm body — must get store-prefixed
            expr[val] = tmp;
            expr[bp] = addr[val];
            eval sys_write[1, bp, 1];
        };
    };
}

// Also define top-level variables with same names to prove no collision
declare func[main] {
    // Limit test: prints 'Z' twice via nested local var in limit body
    op nested.repeat_ch[90, 2];
    // Pred arm test: prints 'A' since 65 > 0, using nested local vars in pred body
    op nested.conditional_write[65];
    // Newline via pred arm: prints \\n since 10 > 0
    op nested.conditional_write[10];
    halt;
}
