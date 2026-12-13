/*
 * std/collections/stack — a LIFO stack (libsig collections) over a vector:
 * push, pop and peek at the top, all O(1) amortised. Allocator-parameterised
 * like every collection here.
 *
 *   use[stack_new from std::collections::stack];
 *   mut st = stack_new[i64][a];
 *   eval st.push[1];  st.peek[];  st.pop[];  st.deinit[];
 */

mode[functional];

use[std::core::errors];
use[std::alloc::allocator];
use[std::collections::vector];
use[vector_new from std::collections::vector];

store stack[T] {
    mut items: vector::vector[T];

    op push[self: stack[T], v: T] return[i64!errors::CoreError] {
        @unsafe {
            return self.items.push[v];
        };
    }

    // the top element; the stack must not be empty
    op pop[self: stack[T]] return[T] {
        @unsafe {
            return self.items.pop[];
        };
    }

    op peek[self: stack[T]] return[T] {
        @unsafe {
            return self.items.last[];
        };
    }

    op count[self: stack[T]] return[i64] {
        return self.items.count[];
    }

    op is_empty[self: stack[T]] return[bool] {
        return self.items.is_empty[];
    }

    op clear[self: stack[T]] {
        self.items.clear[];
    }

    op deinit[self: stack[T]] {
        @unsafe {
            self.items.deinit[];
        };
    }
}

func stack_new[T][a: allocator::allocator] return[stack[T]] {
    return stack[T][items = vector_new[T][a]];
}
