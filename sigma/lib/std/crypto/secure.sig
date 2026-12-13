/*
 * std/crypto/secure — handling secrets in memory: wiping, constant-time
 * comparison, and keeping pages out of swap.
 *
 *   secure::wipe[buf[..]];                  // zero; not optimised away
 *   secure::equal[a, b]                     // constant-time, == for secrets
 *   secure::compare[a, b]                   // constant-time -1 / 0 / 1
 *   secure::lock[buf[..]]?;  ...  secure::unlock[buf[..]];   // mlock(2)
 */

mode[functional];

use[std::crypto::ct];
use[std::crypto::error];
use[std::platform::syscall::calls];

func wipe[buf: mut slice[u8]] {
    ct::zero[buf];
}

func equal[a: slice[u8], b: slice[u8]] return[bool] {
    return ct::eq[a, b];
}

// lexicographic order of equal-length a and b without early exit
func compare[a: slice[u8], b: slice[u8]] return[i64] {
    mut gt: i64 = 0;
    mut lt: i64 = 0;
    mut n       = a.len;
    if[b.len < n] {
        set n = b.len;
    };
    over[i = 0 until n] {
        expr x = a[i] as i64;
        expr y = b[i] as i64;
        // first difference wins: only record while both flags are clear
        expr undecided = 1 - (gt | lt);
        set gt         = gt | (((y - x) >> 63) & 1 & undecided);
        set lt         = lt | (((x - y) >> 63) & 1 & undecided);
    };
    if[gt == 0 && lt == 0 && a.len != b.len] {
        if[a.len > b.len] {
            return 1;
        };
        return 0 - 1;
    };
    return gt - lt;
}

// pin buf's pages in RAM so the secret is never written to swap
func lock[buf: mut slice[u8]] return[i64!error::CryptoError] {
    if[buf.len == 0] {
        return Ok[0];
    };
    mut r: i64 = 0;
    @unsafe {
        set r = calls::sys_mlock[bitcast[addr[buf[0]], i64], buf.len as i64];
    };
    if[r < 0] {
        return Err[error::CryptoError.OutOfMemory];
    };
    return Ok[0];
}

// wipe and unpin
func unlock[buf: mut slice[u8]] {
    ct::zero[buf];
    if[buf.len == 0] {
        return;
    };
    @unsafe {
        calls::sys_munlock[bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}
