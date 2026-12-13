// std/time — clocks and sleeping (book 25.5.5). The implementation is
// time/clock; this module re-exports it so `time::nanos[]` keeps working.

mode[functional];

export use[clock, nanos, now, now_ms, sleep, timer_elapsed, timer_start from std::time::clock];
