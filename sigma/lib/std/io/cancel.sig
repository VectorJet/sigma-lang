/*
 * std/io/cancel — cancellation tokens that compose with any runtime.
 *
 *   mut tok = io::cancel_token_new[]?;
 *   mut crt = io::cancelable[rt, tok];
 *   expr r: io::runtime = addr[crt];
 *   // ... any rt-taking API: stream.read_deadline[r, ...], net::tls_connect_on[r, ...],
 *   //     net::lookup_host_on[r, ...], r.sleep[...], sync waits ...
 *   tok.cancel[];   // from any unit or thread: every wait through r ends Canceled
 *   tok.close[];
 *
 * A token is a shared flag. cancelable[rt, tok] is a runtime that forwards
 * to rt but reports cancel_requested once the token fires, and slices its
 * waits (fd readiness, sleep, cancelable park) so a waiter notices within
 * CANCEL_SLICE_NS. Nothing changes in the APIs that take a runtime: they
 * already turn a cancel request into IOError.Canceled / TlsError.Canceled /
 * ResolveError.Canceled. One token may cover many units and wrappers; a
 * unit's own cancel (io::cancel) still works through the wrapper too.
 *
 * The token handle is plain data (one word), so isolated closures and other
 * threads can capture it. clone adds a reference, close drops one; the last
 * close frees the flag. cancelable[...] borrows rt and the token: both must
 * outlive the wrapper's use, and the wrapper must stay put while in use.
 */

mode[functional];

use[std::io::concurrency];
use[std::sync::atomic];
use[std::alloc::heap];
use[std::alloc::allocator];

// how long a wait through a cancelable runtime sleeps before re-checking
const CANCEL_SLICE_NS: i64 = 10000000;

const TOKEN_FLAG: i64  = 0;
const TOKEN_REFS: i64  = 8;
const TOKEN_BYTES: i64 = 16;

store CancelToken {
    private at: i64;

    // fire the token; idempotent, callable from any thread
    isolated op cancel[self: CancelToken] {
        @unsafe { atomic::store64[self.at + TOKEN_FLAG, 1]; };
    }

    isolated op is_canceled[self: CancelToken] return[bool] {
        @unsafe { return atomic::load64[self.at + TOKEN_FLAG] != 0; };
    }

    // another reference to the same token
    isolated op clone[self: CancelToken] return[CancelToken] {
        @unsafe { atomic::fetch_add64[self.at + TOKEN_REFS, 1]; };
        return CancelToken[at = self.at];
    }

    isolated op close[self: CancelToken] {
        @unsafe {
            if[atomic::fetch_sub64[self.at + TOKEN_REFS, 1] == 1] {
                heap::default_allocator[].free_addr[self.at, TOKEN_BYTES, 16];
            };
        };
    }
}

func cancel_token_new[] return[CancelToken!allocator::AllocError] {
    @unsafe {
        expr at = heap::default_allocator[].alloc_addr[TOKEN_BYTES, 16]?;
        atomic::store64[at + TOKEN_FLAG, 0];
        atomic::store64[at + TOKEN_REFS, 1];
        return Ok[CancelToken[at = at]];
    };
}

// rt, also canceled by tok
func cancelable[rt: noescape concurrency::runtime, tok: CancelToken] return[Cancelable] {
    return Cancelable[inner = concurrency::handle_of[rt], token = tok];
}

private isolated func slice_end[deadline: i64] return[i64] {
    expr s = concurrency::now_ns[] + CANCEL_SLICE_NS;
    if[deadline != 0 && deadline < s] { return deadline; };
    return s;
}

store[concurrency::runtime] Cancelable {
    private inner: concurrency::handle;
    private token: CancelToken;

    isolated op reserve[self: Cancelable, size: i64] return[i64] {
        return self.inner.runtime[].reserve[size];
    }

    isolated op slot[self: Cancelable, fr: i64] return[i64] {
        return self.inner.runtime[].slot[fr];
    }

    isolated op launch[self: Cancelable, fr: i64, code: rawptr, env: rawptr] return[bool] {
        return self.inner.runtime[].launch[fr, code, env];
    }

    isolated op await[self: Cancelable, fr: i64] {
        self.inner.runtime[].await[fr];
    }

    isolated op request_cancel[self: Cancelable, fr: i64] {
        self.inner.runtime[].request_cancel[fr];
    }

    isolated op release[self: Cancelable, fr: i64] {
        self.inner.runtime[].release[fr];
    }

    isolated op cancel_requested[self: Cancelable] return[bool] {
        return self.token.is_canceled[] || self.inner.runtime[].cancel_requested[];
    }

    isolated op yield_now[self: Cancelable] {
        self.inner.runtime[].yield_now[];
    }

    // readiness through the sliced wait, then the inner runtime's syscall
    isolated op read[self: Cancelable, fd: i64, buf: i64, len: i64] return[i64] {
        if[self.wait_fd_until[fd, 1, 0] != concurrency::FD_READY] { return 0 - concurrency::ECANCELED; };
        return self.inner.runtime[].read[fd, buf, len];
    }

    isolated op write[self: Cancelable, fd: i64, buf: i64, len: i64] return[i64] {
        if[self.wait_fd_until[fd, 4, 0] != concurrency::FD_READY] { return 0 - concurrency::ECANCELED; };
        return self.inner.runtime[].write[fd, buf, len];
    }

    isolated op wait_fd[self: Cancelable, fd: i64, ev: i64] return[bool] {
        return self.wait_fd_until[fd, ev, 0] == concurrency::FD_READY;
    }

    isolated op wait_fd_until[self: Cancelable, fd: i64, ev: i64, deadline: i64] return[i64] {
        limit {
            if[self.token.is_canceled[]] { return concurrency::FD_CANCELED; };
            expr r = self.inner.runtime[].wait_fd_until[fd, ev, slice_end[deadline]];
            if[r != concurrency::FD_TIMEOUT] {
                if[r == concurrency::FD_READY && self.token.is_canceled[]] { return concurrency::FD_CANCELED; };
                return r;
            };
            if[deadline != 0 && concurrency::now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
        };
        return concurrency::FD_CANCELED;
    }

    isolated op sleep[self: Cancelable, ns: i64] {
        if[ns <= 0] { return; };
        expr until = concurrency::now_ns[] + ns;
        limit {
            if[self.cancel_requested[]] { return; };
            expr left = until - concurrency::now_ns[];
            if[left <= 0] { return; };
            mut step = left;
            if[step > CANCEL_SLICE_NS] { set step = CANCEL_SLICE_NS; };
            self.inner.runtime[].sleep[step];
        };
    }

    // A cancelable park waits in slices; a slice ending early is a spurious
    // wake-up, which park's contract allows.
    isolated op park[self: Cancelable, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64] {
        if[!cancelable] { return self.inner.runtime[].park[a, v, deadline, false]; };
        if[self.token.is_canceled[]] { return concurrency::PARK_CANCELED; };
        expr r = self.inner.runtime[].park[a, v, slice_end[deadline], true];
        if[r == concurrency::PARK_TIMEOUT] {
            if[self.token.is_canceled[]] { return concurrency::PARK_CANCELED; };
            if[deadline != 0 && concurrency::now_ns[] >= deadline] { return concurrency::PARK_TIMEOUT; };
            return concurrency::PARK_WOKEN;
        };
        return r;
    }

    isolated op unpark[self: Cancelable, a: i64, n: i64] {
        self.inner.runtime[].unpark[a, n];
    }

    isolated op await_until[self: Cancelable, fr: i64, deadline: i64] return[bool] {
        return self.inner.runtime[].await_until[fr, deadline];
    }
}
