#!/bin/bash
# driver_cases.sh [seed] [candidate] — diff the driver's edge cases.
#
# The gate corpus only takes main's happy path; this runs argument errors,
# unreadable inputs, module-resolution errors (missing/nested/duplicate/too
# deep/alias clash) and lexer errors in the main file and in a module, in a
# scratch tree (build/drivercases), and requires identical stdout+stderr,
# exit code and emitted .s from both compilers.
set -u
ROOT=$(pwd)
A=$ROOT/${1:-build/seed/sigc}
B=$ROOT/${2:-build/sigc}
D=build/drivercases
rm -rf $D
mkdir -p $D/sub $D/build $D/std
cp std/*.sig $D/std/
cp tests/test_if_simple.sig $D/sub/ok.sig
: > $D/empty.sig
printf 'use[std.io];\nuse[nested_missing_parent];\ndeclare func[main()] return[void] { }\n' > $D/top.sig
printf 'use[does_not_exist];\n' > $D/nested_missing_parent.sig
printf 'use[std.io];\nuse[std.io];\ndeclare func[main()] return[void] { }\n' > $D/dup.sig
printf 'use[a.b.c.d];\n' > $D/deep.sig
printf 'use[std.io as x];\nuse[std.string as x];\ndeclare func[main()] return[void] { }\n' > $D/alias.sig
printf 'declare func[main()] return[void] { expr[s] = "unterminated\n' > $D/lexerr.sig
printf 'use[lexbad];\ndeclare func[main()] return[void] { }\n' > $D/modlex.sig
printf 'expr[a] = "x\n' > $D/lexbad.sig
printf 'use[sub.inner];\ndeclare func[main()] return[void] { }\n' > $D/subuse.sig
printf 'use[innermost];\n' > $D/sub/inner.sig
printf 'use[std.io];\nstore[io] { var[x]; }\ndeclare func[main()] return[void] { }\n' > $D/shadow.sig

run() { # compiler args...
    local c=$1; shift
    (cd $D && "$c" "$@" > out.txt 2>&1; echo "rc=$?" >> out.txt
     [ -f o.s ] && cat o.s >> out.txt; rm -f o.s; cat out.txt)
}

n=0; bad=0
while IFS= read -r line; do
    read -ra args <<< "$line"
    n=$((n + 1))
    a=$(run "$A" "${args[@]}")
    b=$(run "$B" "${args[@]}")
    tag=$(echo "$b" | grep -m1 -oE 'error\[[A-Z0-9]+\]|usage|AST successfully')
    if [ "$a" != "$b" ]; then
        bad=$((bad + 1))
        echo "DIFF [$line]"
        diff <(echo "$a") <(echo "$b") | head -6
    else
        printf '  same %-32s %-18s %s\n' "[$line]" "$tag" "$(echo "$b" | grep -m1 '^rc=')"
    fi
done <<'EOF'

nofile.sig
sub/ok.sig -o
sub/ok.sig -o o.s
sub/ok.sig x o.s
sub/ok.sig --object
sub/ok.sig -o o.s --object
sub/ok.sig --objectx -o o.s
empty.sig -o o.s
sub -o o.s
top.sig -o o.s
dup.sig -o o.s
deep.sig -o o.s
alias.sig -o o.s
lexerr.sig -o o.s
modlex.sig -o o.s
subuse.sig -o o.s
shadow.sig -o o.s
EOF
echo "driver cases=$n diffs=$bad"
[ $bad -eq 0 ]
