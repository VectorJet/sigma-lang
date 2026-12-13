// A functional root needs a timeline (C045).
// expect-error: C045
mode[functional];
func helper[] return[i64] {
    return 1;
}
