#!/bin/bash
# lexbench.sh <a.bench> <b.bench> [runs] [files...] — interleaved runs of two
# lexbench binaries; prints the minimum ns per file and the b/a ratio, and
# fails if any file's token checksum differs.
A=$1; B=$2; R=${3:-10}; shift 3 2>/dev/null
FILES=${@:-seed/codegen.sig seed/parser.sig seed/semantic.sig}
ta=0; tb=0; rc=0
for f in $FILES; do
    ma=; mb=
    for i in $(seq $R); do
        ra=$($A $f); rb=$($B $f)
        na=${ra%% *}; nb=${rb%% *}
        [ -z "$ma" ] || [ $na -lt $ma ] && ma=$na
        [ -z "$mb" ] || [ $nb -lt $mb ] && mb=$nb
        [ "${ra#* }" = "${rb#* }" ] || { echo "TOKENS DIFFER: $f"; rc=1; }
    done
    printf '%-22s %9d %9d  %.2fx\n' $f $ma $mb $(awk "BEGIN{print $mb/$ma}")
    ta=$((ta + ma)); tb=$((tb + mb))
done
printf '%-22s %9d %9d  %.2fx\n' total $ta $tb $(awk "BEGIN{print $tb/$ta}")
exit $rc
