// tests/aa/bb/cc.sig — Phase 4 Step 4 module fixture reached via a
// 3-component import path: use[aa.bb.cc] resolves to aa/bb/cc.sig
// (relative to the importing file's directory).
//
// The namespace is the LAST path component ("cc"), so members are reached
// qualified: cc.double[...] / cc.VALUE.
const[int][VALUE] = 21;

declare func[double(x)] return[int] {
    return x * 2;
}
