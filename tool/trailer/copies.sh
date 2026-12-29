#!/bin/bash
# The copies people get, from the master. usage: copies.sh <master.mp4> <folder> [upload|site]
# upload.mp4: 1080p 60 fps for X (140 s, 512 MB) and LinkedIn (30 Mbps). site.mp4: under Cloudflare's 25 MiB a file.
set -e; in=$1; out=$2; mkdir -p "$out"; C="-pix_fmt yuv420p -profile:v high -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart"; F="scale=1920:1080:flags=lanczos"; ONLY=${3:-}; T=${HEAVY_JOBS:-3}
two() { ffmpeg -y -loglevel error -filter_threads $T -threads $T -i "$in" -vf "$F" -an -c:v libx264 -threads $T -preset slow -b:v $1 -maxrate $2 -bufsize $3 -pass 1 -passlogfile "$out/$4" $C -f null /dev/null; ffmpeg -y -loglevel error -filter_threads $T -threads $T -i "$in" -vf "$F" -c:v libx264 -threads $T -preset slow -b:v $1 -maxrate $2 -bufsize $3 -pass 2 -passlogfile "$out/$4" $C -c:a aac_at -b:a $5 "$out/$4.mp4"; rm -f "$out/$4"*.log*; }
long=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$in")
[ "$ONLY" = site ] || two 24M 28M 40M upload 256k
# Film grain costs more than it shows at this size, so most of it goes.
F="hqdn3d=1.2:1.2:4:4,$F"; [ "$ONLY" = upload ] || two $(python3 -c "print(int(25.1e6*8/$long/1000-200))")k 9M 14M site 192k; ls -la "$out"
