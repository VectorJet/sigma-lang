declare func[main()] return[void] {
    expr[x] = 7;
    expr[p] = addr[x];
    op set[deref[p]] = 42;
    expr[val] = deref[p];
    vec[byte][buf] size[16];
    expr[buf_ptr] = addr[buf];
}
