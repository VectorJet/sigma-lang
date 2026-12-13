// A store exported by a module.
store rect {
    w: i64;
    h: i64;
    op area[self: rect] return[i64] {
        return self.w * self.h;
    }
}
