// expect-error: 1 error[P001]

use[std.io];

declare func[main] {
    limit[i = 0 {
        op io.println[i];
    }
}
