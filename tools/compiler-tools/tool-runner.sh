#!/bin/sh
# tools/compiler-tools/tool-runner.sh NAME... — std's tool drivers (sigc
# fmt/nit) prebuilt into build/tools/NAME.runner, which sigc runs as is
# (runner.sig: tool_prebuilt). Rebuilt when missing or older than a file its
# deps list (build/tools/NAME.d) or than build/sigc. One at a time: each
# compile takes ~400 MB, so no suite or tool builds one beside other work.
set -e
cd "$(dirname "$0")/../.."
mkdir -p build/tools
for t in "$@"; do
	r=build/tools/$t.runner d=build/tools/$t.d
	if [ -x "$r" ] && [ -f "$d" ] && [ ! build/sigc -nt "$r" ] &&
		[ -z "$(xargs -r sh -c 'for f; do [ "$f" -nt "$0" ] && { echo "$f"; break; }; done' "$r" < "$d")" ]; then
		continue
	fi
	printf '  %-7s %s\n' RUNNER "$r"
	build/sigc -t "$(uname -m | sed 's/aarch64/arm64/;s/x86_64/amd64/;s/riscv64/rv64/')" sigma/lib/std/$t/driver.sig --whole -O1 \
		-L "$PWD/" -L "$PWD/sigma/compiler/core" --no-receipt -o "$r.tmp" --deps "$d" && mv "$r.tmp" "$r"
done
