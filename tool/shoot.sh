#!/bin/bash
# Build one entry point and photograph it. usage: tool/shoot.sh <entry.dart> <build name> <shots dir> [--no-build] name=query ...
set -e; cd "$(dirname "$0")/.."; entry=$1; name=$2; shots=$3; shift 3
if [ "$1" = "--no-build" ]; then shift; else flutter build web --release --wasm --no-pub --no-web-resources-cdn -t "$entry" -o "build/$name" > "build/$name.log" 2>&1 || { tail -40 "build/$name.log"; exit 1; }; fi
[ $# -gt 0 ] && NODE_PATH="$BENCH_MODULES" node tool/bench.mjs "build/$name" "$shots" "${SECS:-1}" "$@"
