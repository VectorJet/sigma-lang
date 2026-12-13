use[lib::util];
use[vendor::pkg::api];
func main[] return[i64] {
    return util::value[] + api::value[] + (@embedFile["data/n.txt"].len as i64);
}
