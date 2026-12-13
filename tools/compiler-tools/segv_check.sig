use[fe_alloc, rt_install_segv from rt];
func main[] return[i64] {
    @unsafe {
        rt_install_segv[fe_alloc[65536]];
        return deref[bitcast[0 +% 16, rawptr], i64];
    };
}
