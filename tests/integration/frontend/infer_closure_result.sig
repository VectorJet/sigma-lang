// Type arguments are inferred through closure types and T!E (book 16.2).
// expect-exit: 9
errset JobError { Corrupt; Lost; }
func run_it[E][f: closure[] return[i64!E]] return[i64] {
    expr v = f[] catch[e] { return 9; };
    return v;
}
func main[] return[i64] {
    return run_it[closure[][] return[i64!JobError] { return Err[JobError.Corrupt]; }];
}
