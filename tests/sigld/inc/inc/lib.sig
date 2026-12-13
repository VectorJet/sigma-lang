// edited by tests/harness/sigld.sig: VALUE and the PAD block change between links
func value[] return[i64] {
    return 7; // VALUE
}

func twice[x: i64] return[i64] {
    return x * 2;
}

func code[] return[i64] {
    return 3;
}
// PAD
