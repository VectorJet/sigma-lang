// Test: const binding with nullable union type int | null assigned null
// Verifies that sem_types_conflict correctly accepts null for int|null.
// skip
// expect-out-raw: 0

use[std.io];

const[int | null][x] = null;

declare func[main]() return[void] {
    op io.out[int][x];
}
