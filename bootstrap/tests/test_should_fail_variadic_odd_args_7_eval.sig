// expect-error: 1 error[P001]

use[io]
declare func[main()] {
    eval io.out[str, "a", int, 1, byte, 65, bool];  // 7 items = odd: bool has no matching value
}
