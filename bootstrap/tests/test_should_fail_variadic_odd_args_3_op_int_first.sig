// expect-error: 1 error[P001]

use[io]
declare func[main()] {
    op io.out[int, 42, str];  // 3 items = odd: str has no matching value
}
