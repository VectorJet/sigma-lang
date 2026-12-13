store[modbad] {
    declare op[double(x)] {
        return x * 2;
    }
    declare op[broken()] return[int] {
    }
}
