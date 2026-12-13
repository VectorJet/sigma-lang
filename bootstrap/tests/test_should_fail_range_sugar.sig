// Spec §11: range sugar in limit (i -> n desugars to i=0; i<n; i+=1)
// expect-error: 1 error[P001]

use[std.io];

declare func[main]() return[void] {
    limit[i -> 5] {
        eval println[i];
    }
}
