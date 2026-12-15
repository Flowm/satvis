#!/bin/sh
# Prints the UDID of the available simulator named $1 on runtime $2, e.g.
# "iOS 27.2". Without $2, on the newest runtime that has one: names repeat across
# installed runtimes, and the newest is listed last.
set -eu

udid=$(xcrun simctl list devices available | awk -v name="$1" -v runtime="${2:-}" '
  /^-- / { listed = runtime == "" || index($0, "-- " runtime) == 1; next }
  # Names can contain parentheses. Only the UDID marks the end of the name.
  listed && match($0, / \([[:xdigit:]-]{36}\) /) && substr($0, 1, RSTART-1) == "    " name {
    id = substr($0, RSTART+2, 36)
  }
  END { print id }
')
[ -n "$udid" ] || { echo "No available simulator named $1${2:+ on $2}" >&2; exit 1; }
echo "$udid"
