#!/bin/bash
# Builds the game if needed, starts it, and opens it in Chrome. usage: ./play.sh [port]
set -e; cd "$(dirname "$0")"; port=${1:-8111}
[ -f route_data/road.bin ] || tool/get_road_data.sh
newest=$(find lib assets web pubspec.yaml -type f -newer build/game/main.dart.wasm 2>/dev/null | head -1 || true)
if [ ! -f build/game/main.dart.wasm ] || [ -n "$newest" ]; then
  command -v flutter >/dev/null || { echo "Flutter is needed: https://docs.flutter.dev/get-started/install"; exit 1; }
  echo "Building the game (a minute or two)..."; flutter pub get >/dev/null
  flutter build web --release --wasm --no-web-resources-cdn -o build/game > build-game.log 2>&1 || { tail -30 build-game.log; exit 1; }; rm -f build-game.log
fi
page="http://127.0.0.1:$port/"
(sleep 1; case "$(uname)" in Darwin) open -a "Google Chrome" "$page" 2>/dev/null ;; *) google-chrome "$page" >/dev/null 2>&1 || xdg-open "$page" 2>/dev/null ;; esac || echo "Open $page in Chrome") &
exec python3 tool/serve.py "$port"
