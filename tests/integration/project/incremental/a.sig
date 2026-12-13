// One importer of box (book 18.12).
use[box from box];
func from_a[] return[i64] {
    expr b = box[i64][v = 40];
    return b.get[];
}
