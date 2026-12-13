// The other importer of box.
use[box from box];
func from_b[] return[i64] {
    expr b = box[i64][v = 2];
    return b.get[];
}
