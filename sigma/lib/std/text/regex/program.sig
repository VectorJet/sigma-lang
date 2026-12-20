/*
 * std/text/regex/program — the instructions a pattern compiles to, shared by
 * the compiler (std/text/regex), the DFA (regex/dfa) and the capture pass
 * (regex/capture). Pike's instruction set: three words an instruction,
 * [op, x, y]; jumps are relative, in instructions.
 */
mode[functional];

use[std::core::strings];

const MULTILINE: i64 = 1;
const DOTALL: i64    = 2;

const OP_CHAR: i64  = 1; // x: the byte
const OP_ANY: i64   = 2; // . (no newline unless DOTALL)
const OP_CLASS: i64 = 3; // x: the class's index (4 words of bits each)
const OP_BOL: i64   = 4;
const OP_EOL: i64   = 5;
const OP_WORDB: i64 = 6;
const OP_NWORD: i64 = 7;
const OP_SAVE: i64  = 8;  // x: the capture slot (2 per group)
const OP_SPLIT: i64 = 9;  // try pc + x, then pc + y
const OP_JMP: i64   = 10; // pc + x
const OP_MATCH: i64 = 11;

const NSLOT: i64 = 20; // group 0 and groups 1..9, start and end each

// the byte past either end of the text
const EDGE: i64 = 256;

const NEWLINE: i64 = 10;

// \w, for a byte or EDGE
func is_word[c: i64] return[bool] {
    return c < EDGE && (strings::is_alnum[c as u8] || c == 95);
}

// does assertion op hold between bytes prev and next (EDGE outside the text)?
func holds[op_code: i64, prev: i64, next: i64, flags: i64] return[bool] {
    if[op_code == OP_BOL] {
        return prev == EDGE || (prev == NEWLINE && (flags & MULTILINE) != 0);
    };
    if[op_code == OP_EOL] {
        return next == EDGE || (next == NEWLINE && (flags & MULTILINE) != 0);
    };
    return (is_word[prev] != is_word[next]) == (op_code == OP_WORDB);
}
