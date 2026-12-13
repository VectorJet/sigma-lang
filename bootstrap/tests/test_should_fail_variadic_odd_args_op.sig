// expect-error: 1 error[P001]

use[io]
declare func[main()] {
    op io.out[str, "hello", int];  // odd: missing value for "int"
}