// Malformed declarations are S103; raising an undeclared code is S104.
@zork code["APP001", error, "Bad thing", ""];
@zork frobnicate["x"];
@zork code["lower1", error, "x", ""];
func main[] return[i64] {
    @zork[error, "NOPE001", "unknown"];
    @zork[warning, "APP001", "wrong severity"];
    return 0;
}
