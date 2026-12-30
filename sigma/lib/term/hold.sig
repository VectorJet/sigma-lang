/*
 * term/hold — hold a program's own output while a full-screen view owns the
 * terminal. The descriptor work is std::io::hold's; see there.
 */

mode[functional];

export use[hold, hold_new from std::io::hold];
