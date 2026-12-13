#!/bin/sh
# Wait until mGBA's gdb stub is listening on port 2345.
#
# Source this file and call wait_gdb.  The emulator usually opens the stub in
# under a second, so polling for the listening socket is much faster than a
# fixed delay.  Fall back to the old five-second wait when neither ss nor
# netstat is available.
wait_gdb() {
	if command -v ss >/dev/null 2>&1; then
		i=0
		while [ "$i" -lt 250 ]; do
			[ -n "$(ss -ltnH 'sport = :2345' 2>/dev/null)" ] && return 0
			sleep 0.02
			i=$((i + 1))
		done
		return 1
	fi
	if command -v netstat >/dev/null 2>&1; then
		i=0
		while [ "$i" -lt 250 ]; do
			netstat -ltn 2>/dev/null | grep -q '[:.]2345 ' && return 0
			sleep 0.02
			i=$((i + 1))
		done
		return 1
	fi
	sleep 5
}
