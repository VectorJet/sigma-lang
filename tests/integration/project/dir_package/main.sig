// a directory is a package: shapes/ is one namespace of a.sig and b.sig
use[shapes];
use[area from shapes];
func main[] return[i64] { return shapes::total[] + area[2]; }
