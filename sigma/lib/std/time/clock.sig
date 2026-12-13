// std/time/clock — clocks and sleeping (book 25.5.5), on std/platform/syscall's
// clock_gettime and nanosleep. Times are milliseconds (sleep's unit) unless
// the op says otherwise: clock is monotonic, now is wall-clock seconds.

mode[functional];

use[std::platform::syscall::calls];

const REALTIME: i64  = 0;
const MONOTONIC: i64 = 1;

mut timer_mark: i64 = 0;

// monotonic nanoseconds
func nanos[] return[i64] {
    @unsafe {
        mut ts: array[i64, 2] = [0, 0];
        calls::sys_clock_gettime[MONOTONIC, bitcast[addr[ts[0]], i64]];
        return ts[0] * 1000000000 + ts[1];
    };
}

// monotonic milliseconds
func clock[] return[i64] {
    return nanos[] / 1000000;
}

// wall-clock seconds since the epoch
func now[] return[i64] {
    @unsafe {
        mut ts: array[i64, 2] = [0, 0];
        calls::sys_clock_gettime[REALTIME, bitcast[addr[ts[0]], i64]];
        return ts[0];
    };
}

// wall-clock milliseconds since the epoch
func now_ms[] return[i64] {
    @unsafe {
        mut ts: array[i64, 2] = [0, 0];
        calls::sys_clock_gettime[REALTIME, bitcast[addr[ts[0]], i64]];
        return ts[0] * 1000 + ts[1] / 1000000;
    };
}

func sleep[ms: i64] {
    @unsafe {
        mut req: array[i64, 2] = [ms / 1000, (ms % 1000) * 1000000];
        calls::sys_nanosleep[bitcast[addr[req[0]], i64], 0];
    };
}

func timer_start[] {
    set timer_mark = clock[];
}

// milliseconds since timer_start
func timer_elapsed[] return[i64] {
    return clock[] - timer_mark;
}
