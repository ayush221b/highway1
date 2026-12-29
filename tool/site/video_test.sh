#!/bin/bash
# Asks a server for parts of the trailer and compares them with the file. usage: video_test.sh <address of trailer.mp4> <file>
U=$1; F=$2; Z=$(wc -c < "$F" | tr -d ' '); D=$(mktemp -d); bad=0
for r in 0-1 0- 1000000-1999999 $((Z-500))- -300 20000000-20000099 $((Z+5))-; do
  curl -s -o "$D/part" -D "$D/head" -r "$r" "$U"; python3 - "$r" "$F" "$D/part" "$D/head" <<'P' || bad=1
import re, sys
r, f, p, h = sys.argv[1:]; d = open(f, 'rb').read(); a, b = r.split('-'); want = d[int(a):(int(b)+1 if b else None)] if a else d[-int(b):]
got = open(p, 'rb').read(); head = open(h).read(); status = re.findall(r'^HTTP\S* (\d+)', head, re.M)[-1]; ok = got == want and status == ('206' if want else '416'); print('ok  ' if ok else 'FAIL', r, status, len(got), 'bytes'); sys.exit(not ok)
P
done; rm -r "$D"; exit $bad
