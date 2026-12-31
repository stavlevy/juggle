#!/bin/bash
# Checks the running Juggle against the apps it watches: does it say "working" and "needs you" where Grok Bot, Cursor
# and Done do? Prints what is wrong, with the sessions' titles (keep those out of commits and pull requests).
# Usage: bash scripts/live-check.sh [seconds, 30 when left out; --compile only builds it]
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
cp scripts/live-check.swift "$build/main.swift"
swiftc -O -swift-version 5 ${SDKROOT:+-sdk "$SDKROOT"} \
  Sources/Juggle/{AgentApps,AgentWindows,FolderWatch,DoneWatcher,DoneLabels}.swift "$build/main.swift" -o "$build/live-check"
[ "${1:-}" = --compile ] && exit
"$build/live-check" "${1:-30}"
