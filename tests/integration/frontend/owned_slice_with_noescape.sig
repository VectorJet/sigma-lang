// An owned slice parameter takes the allocation; it is not an implicit
// noescape view. A separate noescape out-pointer must not make returning the
// owned slice look like a borrow from this call's frame.
func return_owned[s: own slice[i64], ok: noescape ptr[bool]] return[own slice[i64]] {
    set deref[ok] = true;
    return s;
}

func main[] {
}
