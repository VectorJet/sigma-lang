// Variance is part of a tensor's type (book 2.2.3): tensors that differ
// only in variance are different types.
// expect-error: S005
func main[] {
    expr a: array[f64, 2, 2] = [[1.0, 0.0], [0.0, 1.0]];
    expr co = a as tensor[f64, rank=2, dims=[2, 2], variance=covariant];
    expr contra: tensor[f64, rank=2, dims=[2, 2], variance=contravariant] = co;
}
