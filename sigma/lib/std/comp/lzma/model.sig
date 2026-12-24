/*
 * std/comp/lzma/model — what the LZMA encoder and decoder have to agree on:
 * the adaptive probabilities, laid out in one array, and the state machine
 * that chooses among them.
 */

mode[functional];

use[std::comp::error];
use[std::comp::lzma];

// where each kind of probability begins
const IS_MATCH: i64   = 0;   // state, position
const IS_REP: i64     = 192; // state
const IS_REP0: i64    = 204; // state: 0 = the latest distance
const IS_REP1: i64    = 216;
const IS_REP2: i64    = 228;
const REP0_LONG: i64  = 240;  // state, position: 0 = a single byte
const SLOT: i64       = 432;  // 4 length classes of 64
const SPECIAL: i64    = 688;  // the low bits of middling distances
const ALIGN: i64      = 816;  // the low four bits of long ones
const LENGTH: i64     = 832;  // two choices, 16 x 8 low, 16 x 8 middle, 256 high
const REP_LENGTH: i64 = 1346;
const LITERAL: i64    = 1860; // 768 for each context, 16 contexts at most
const MODEL_SIZE: i64 = 14148;

const LENGTH_LOW: i64    = 2;
const LENGTH_MIDDLE: i64 = 130;
const LENGTH_HIGH: i64   = 258;

const MIN_MATCH: i64 = 2;
const MAX_MATCH: i64 = 273;

const HALF: u16      = 1024; // of 2048: nothing known
const PROB_BITS: u32 = 11;
const PROB_ONE: u32  = 2048;
const LEARN: u32     = 5;
const RANGE_LOW: u32 = 16777216; // below this a byte moves in or out

// states 0 to 6: a literal came last; 7 and up: a match did
const FIRST_MATCH_STATE: i64 = 7;

internal func after_literal[state: i64] return[i64] {
    if[state < 4] { return 0; };
    if[state < 10] { return state - 3; };
    return state - 6;
}

// `kind`: 0 a match, 1 a repeated distance, 2 one byte at the latest distance
internal func after_match[state: i64, kind: i64] return[i64] {
    if[state < FIRST_MATCH_STATE] { return 7 + kind; };
    if[kind == 0] { return 10; };
    return 11;
}

// how many bits of a literal's position and of the byte before it choose its
// probabilities, and how many bits of the position go into the rest
store Properties {
    mut lc: i64;
    mut lp: i64;
    mut pb: i64;
}

// LZMA itself goes up to lc 8 and lp 4, but nothing in use passes lc + lp 4,
// and neither does LZMA2.
internal func read_properties[b: u8] return[Properties!error::CompError] {
    expr v = b as i64;
    if[v >= 225] { return Err[error::CompError.CorruptData]; };
    expr p = Properties[lc = v % 9, lp = v / 9 % 5, pb = v / 45];
    if[p.lc + p.lp > 4] { return Err[error::CompError.UnsupportedVersion]; };
    return Ok[p];
}
