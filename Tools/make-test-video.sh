#!/bin/zsh
# Makes test clips for checking playback smoothness. Each frame carries its own frame
# number as 16 black/white blocks (bit 0 at the left, 240×120 px each at 4K) across the
# vertical middle of the frame, so a Syphon client can detect skipped or repeated frames.
#
# Usage: Tools/make-test-video.sh [outdir]   (default: build/testmedia; needs ffmpeg)
set -euo pipefail
out=${1:-build/testmedia}
mkdir -p "$out"

make_clip() {  # name width height fps seconds codec-args...
  local name=$1 w=$2 h=$3 fps=$4 secs=$5; shift 5
  local bw=$((w / 16)) bh=$((h / 18)) by=$((h / 2 - h / 36))
  ffmpeg -loglevel error -y \
    -f lavfi -i "testsrc2=size=${w}x${h}:rate=${fps}:duration=${secs}" \
    -f lavfi -i "color=black:size=16x1:rate=${fps}:duration=${secs},format=gray,geq=lum='if(mod(floor(N/pow(2\,X))\,2)\,255\,0)'" \
    -filter_complex "[1]scale=${bw}*16:${bh}:flags=neighbor[c];[0][c]overlay=0:${by}:shortest=1,format=yuv420p" \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
    "$@" "$out/$name"
  echo "$out/$name"
}

make_clip counter-4k60-hevc.mov 3840 2160 60 20 -c:v hevc_videotoolbox -b:v 60M -tag:v hvc1
make_clip counter-4k30-h264.mp4 3840 2160 30 20 -c:v h264_videotoolbox -b:v 40M
make_clip counter-4k30-prores.mov 3840 2160 30 10 -c:v prores_videotoolbox -profile:v proxy
