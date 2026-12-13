// E011: wrong-signature rebind of a func-typed store-op param field inside
// an op body. op set[p.cb] = addr[add2] where p is a p[inner] param and cb
// is func[int, int] return[int] — the op-body path (sem_op_set_target_type
// via sem_dot_write_field_type) must reject the 1-arg function pointer.
// expect-error: 1 error[S011]

use[std.io];
use[reg];

store[inner] {
    func[int, int] return[int] [cb];
}

store[reg] {
    declare op[rebind(p[inner])] {
        op set[p.cb] = addr[add2];  // E011: func[int,int] vs func[any]
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[add2(c)] return[int] {
    return c * 2;
}

declare func[main()] return[void] {
    expr[inn] = inner[cb = addr[add]];
    eval reg.rebind[inn];
}
