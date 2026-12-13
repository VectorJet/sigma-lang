// A generated store gets the checks a handwritten one does (book 22.5.1):
// two fields of one name are D024.
// expect-error: D024
@comptime func twin[] return[expr] {
    return @make_store["twin_s", @field["a", i64] ++ @field["a", i32]];
}
@comptime {
    twin[];
};
func main[] {
}
