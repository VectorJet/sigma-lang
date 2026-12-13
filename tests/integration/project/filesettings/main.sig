// book 24.19: the settings beyond opt, each for one directory's files
use[chk::idx];
use[ctr::pos];
use[dbg::info];
mut G_n: i64 = 9;
mut G_z: i64 = 0;
func main[] return[i64] {
    return idx::probe[G_n] + pos::half[G_z] + info::flag[];
}
