// Malformed @zork schema declarations are S103.
@zork schema["empty"];
@zork schema["typed", 3];
@zork schema["fine", "a", "b+"];
func main[] return[i64] { return 0; }
