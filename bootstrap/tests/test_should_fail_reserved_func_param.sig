// Should fail: reserved control-flow keyword used as a function parameter name.
// expect-error: 1 error[P036]

declare func[bad(if)] return[void] {
}

declare func[main] return[void] {
}
