// expect-error: 1 error[P001]

use[io]
declare func[main()] {
    eval io.out[str, "hello", int, 42, bool];  // odd: missing value for "bool"
}