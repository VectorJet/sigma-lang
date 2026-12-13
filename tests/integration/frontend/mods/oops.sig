// an errset and a store enum for qualified_patterns.sig
errset Oops { Bad; Worse; }
store[enum] Shape { Dot; Box[i64]; }
func mk[n: i64] return[Oops] {
    if[n == 0] {
        return Oops.Bad;
    };
    return Oops.Worse;
}
