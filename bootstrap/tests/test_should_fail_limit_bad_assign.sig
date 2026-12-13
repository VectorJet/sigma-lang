// expect-error: 1 error[P001]

use[std.io];

declare func[main] {
    limit[5 = 0][i < 5][i += 1] {
        op io.println[i];
    }
}
