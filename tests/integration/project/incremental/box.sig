// A generic store both a.sig and b.sig instantiate as box[i64]: each
// module emits the instance, weak, and the link keeps one (book 18.12.3).
store box[T] {
    v: T;
    op get[self: box[T]] return[T] {
        return self.v;
    }
}
