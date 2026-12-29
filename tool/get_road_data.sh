#!/bin/bash
# Downloads the road, ground and aerial photos the game drives on (1.1 GB) into route_data/. usage: tool/get_road_data.sh
set -e; cd "$(dirname "$0")/.."
url=${ROAD_DATA_URL:-https://github.com/ayush221b/highway1/releases/download/road-data-1/highway1-road-data.tar.gz}
sum=da071536e597351228c3aa1f086b2a7f08f5b6aec56891e62fb1ff87bedcd47e
file=highway1-road-data.tar.gz
echo "Downloading the road (1.1 GB). Run this again to continue if it stops."
curl -fL -C - -o "$file" "$url" || { [ -f "$file" ] || exit 1; }
if command -v shasum >/dev/null; then got=$(shasum -a 256 "$file"); else got=$(sha256sum "$file"); fi
[ "${got%% *}" = "$sum" ] || { echo "The download is damaged or incomplete. Delete $file and try again."; exit 1; }
mkdir -p route_data && tar -xzf "$file" -C route_data && rm "$file"
echo "Done. Start the game with ./play.sh"
