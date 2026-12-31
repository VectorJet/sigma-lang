/*
 * std/sync/mailbox — messages from any thread to a thread that waits on
 * descriptors: a bounded queue (std::sync::channel) with an eventfd that is
 * readable while there is something to take, so an event loop polls it next
 * to its terminal and sockets.
 *
 *   match mailbox::new[Msg][64] {
 *       Ok[box] => ...   box.post[m] in any thread; in the loop, when
 *                        box.fd[] is readable: mut m: Msg;
 *                        limit[box.take[addr[m]]] { ... };
 *       Err[e] => ...
 *   };
 *
 * A Mailbox is a handle: copies name the same queue. Messages are copied
 * bytewise, so whatever a message points at must outlive its delivery.
 */

mode[functional];

use[std::alloc::page];
use[std::core::errors];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::sync::channel];

const BLOCK: i64  = 4096;
const CH_OFF: i64 = 64;

store Mailbox[T] {
    blk: i64; // one page: the eventfd at 0, the channel at CH_OFF

    // the descriptor to wait on: readable until take has found it empty
    isolated op fd[self: Mailbox[T]] return[i64] {
        @unsafe {
            return deref[bitcast[self.blk, rawptr], i64];
        };
    }

    // queue v and wake the waiter; false when the mailbox is full
    isolated op post[self: Mailbox[T], v: T] return[bool] {
        @unsafe {
            expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            if[!cp.try_send[v]] {
                return false;
            };
            mut one: array[i64, 1] = [1];
            calls::sys_write[self.fd[], bitcast[addr[one[0]], i64], 8];
            return true;
        };
    }

    // the oldest message into dst; false when there is none
    isolated op take[self: Mailbox[T], dst: noescape ptr[T]] return[bool] {
        @unsafe {
            expr cp   = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            expr into = bitcast[dst, i64];
            if[cp.try_recv_into[into]] {
                return true;
            };
            // empty: clear the wake-up, then look again for a post that
            // came in between
            mut n: array[i64, 1] = [0];
            calls::sys_read[self.fd[], bitcast[addr[n[0]], i64], 8];
            return cp.try_recv_into[into];
        };
    }

    // free it; no thread may still use any copy of the handle
    op deinit[self: Mailbox[T]] {
        @unsafe {
            expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            calls::sys_close[self.fd[]];
            cp.deinit[];
            page::page_allocator[].free_addr[self.blk, BLOCK, 16];
        };
    }
}

// a mailbox holding up to cap messages
isolated func new[T][cap: i64] return[Mailbox[T]!errors::CoreError] {
    @unsafe {
        expr pg = page::page_allocator[];
        match pg.alloc_addr[BLOCK, 16] {
            Ok[p] => {
                expr fd = calls::sys_eventfd2[0, consts::EFD_CLOEXEC | consts::EFD_NONBLOCK];
                if[fd < 0] {
                    pg.free_addr[p, BLOCK, 16];
                    return Err[errors::CoreError.OutOfMemory];
                };
                match channel::channel_new[T][pg, cap] {
                    Ok[ch] => {
                        set deref[bitcast[p, rawptr], i64]                       = fd;
                        set deref[bitcast[p + CH_OFF, ptr[channel::channel[T]]]] = ch;
                        return Ok[Mailbox[T][blk = p]];
                    },
                    Err[e] => {
                        calls::sys_close[fd];
                        pg.free_addr[p, BLOCK, 16];
                        return Err[errors::CoreError.OutOfMemory];
                    },
                };
            },
            Err[e] => {
                return Err[errors::CoreError.OutOfMemory];
            },
        };
    };
}
