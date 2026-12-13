// expect-out-raw: 1\n1\n9\n1\n1\n9\n1\n1\n9\n

use[std.io];

// Nested loop stress test: outer limit[3] × inner limit[2] with println calls.
// Tests multi-level register preservation across nested loop boundaries.
//
// The outer limit loop saves its iteration counter (rax) on the stack via
// push/pop.  The inner limit also uses rax for its own counter — the outer
// counter stays on the stack.  println pushes rbp, allocates 64 bytes of
// stack, and clobbers rdi/rsi/rdx/rax/rbx/rcx.  If any callee-saved
// register (rbp, rbx, rsp) or the stack itself were corrupted, the loop
// counts would drift and the output would be wrong.
//
// Expected output:
//   1\n1\n9\n1\n1\n9\n1\n1\n9\n
//   (3 outer iterations × (2 inner prints + 1 separator print))

declare func[main]() return[void] {
    limit[i = 0][i < 3][i += 1] {                  // outer: 3 iterations
        limit[j = 0][j < 2][j += 1] {              // inner: 2 println calls per outer iteration
            eval println[1];
        }
        eval println[9];       // separator between outer iterations
    }
}
