#!/bin/bash
# Puts together what the website serves at /play/highway1/, in build/site: about 130 compressed packs instead of
# 9,000 files. usage: tool/site/build.sh [--no-build] [--no-pack]
set -e; cd "$(dirname "$0")/../.."; out=build/site; at=$out/play/highway1; flutter=$(command -v fvm >/dev/null && echo fvm flutter || echo flutter)
[[ " $* " == *" --no-build "* ]] || $flutter build web --release --wasm --no-web-resources-cdn --base-href /play/highway1/ --dart-define=ROAD=road/ -o build/web-site
[[ " $* " == *" --no-pack "* ]] || { rm -rf build/packs; python3 tool/site/pack.py build/web-site route_data tool/site/start.txt build/packs; }
rm -rf $out; mkdir -p $at/canvaskit/chromium; cp build/packs/* tool/site/packs.js $at/; (cd build/web-site && cp -R icons favicon.png manifest.json version.json flutter_bootstrap.js main.dart.mjs main.dart.js "$OLDPWD/$at/")
# The renderers for browsers that cannot run the main one. The main one is in the start pack.
for f in skwasm.js skwasm_heavy.js skwasm_heavy.wasm canvaskit.js canvaskit.wasm chromium/canvaskit.js chromium/canvaskit.wasm; do cp build/web-site/canvaskit/$f $at/canvaskit/$f; done
sed 's#<!-- packs -->#<script src="packs.js"></script>#' build/web-site/index.html > $at/index.html; grep -q 'src="packs.js"' $at/index.html
cp tool/site/_headers $out/_headers; for f in share.jpg trailer.mp4; do [ -f tool/site/$f ] && cp tool/site/$f $at/ || echo "missing: tool/site/$f"; done
echo "{\"size\": $(wc -c < tool/site/trailer.mp4 | tr -d ' ')}" > build/trailer.json
n=$(find $out -type f | wc -l | tr -d ' '); big=$(find $out -type f -size +25600k | head -3)
echo "$n files, $(du -sh $out | cut -f1). Cloudflare takes 20,000 files of 25 MB each."; [ "$n" -lt 20000 ] && [ -z "$big" ] || { echo "over a limit: $big"; exit 1; }
