#!/bin/bash
# Lets a phone or tablet on the same Wi-Fi play. Stop it with Ctrl+C. usage: ./phone.sh [port]
set -e; cd "$(dirname "$0")"; port=${1:-8112}
wifi=$(networksetup -listallhardwareports | awk '/Wi-Fi/{getline; print $2}'); address=$(ipconfig getifaddr "$wifi") || { echo "This Mac is not on Wi-Fi."; exit 1; }
[ -f build/game/main.dart.wasm ] || { echo "Run ./play.sh once first: it builds the game."; exit 1; }
echo "On the phone, open http://$address:$port/"
HOST=$address exec python3 tool/serve.py "$port"
