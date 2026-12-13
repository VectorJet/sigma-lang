// A module exporting a named profile and functions that promise it
// (profiles.sig, err_profile_import.sig).
export profile isr = [no_alloc, no_panic, bounded_stack];

@profile[isr]
export func tick[a: u32] return[u32] {
    return a +% 1;
}

export func plain[a: u32] return[u32] {
    return a +% 2;
}
