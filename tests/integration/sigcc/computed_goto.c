// sigcc: GNU labels as values and computed goto. sigIL has no indirect
// jump to a block, so &&label is the label's number in its function and
// goto *e a switch over the function's numbered labels. main returns 42
// when every check holds.

static int fails;
#define CHECK(c) do { if (!(c)) fails++; } while (0)

// a threaded interpreter, its table static and constant
static int run(const unsigned char *code) {
  static void *ops[] = {&&op_halt, &&op_inc, &&op_dbl, &&op_dec};
  int acc = 0;
  goto *ops[*code++];
op_inc:
  acc++;
  goto *ops[*code++];
op_dbl:
  acc *= 2;
  goto *ops[*code++];
op_dec:
  acc--;
  goto *ops[*code++];
op_halt:
  return acc;
}

// label values kept in locals, compared, and as differences
static int pick(int k) {
  void *a = &&la, *b = &&lb;
  void *to = k ? a : b;
  CHECK(a != b && to == (k ? a : b));
  CHECK(&&lb - &&la == b - a);
  goto *to;
la:
  return 10;
lb:
  return 20;
}

int main(void) {
  static const unsigned char prog[] = {1, 1, 2, 2, 3, 1, 2, 0}; // ((2*2*2)-1+1)*2
  CHECK(run(prog) == 16);
  CHECK(pick(1) == 10 && pick(0) == 20);
  return fails ? fails : 42;
}
