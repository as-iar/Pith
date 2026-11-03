#!/bin/bash
# Runs conversions and tools through Pith's CLI mode. Needs ./build.sh first.
set -e
B="$(cd "$(dirname "$0")" && pwd)/Pith.app/Contents/MacOS/Pith"
T=$(mktemp -d); cd "$T"
ffmpeg -loglevel error -f lavfi -i testsrc=d=1:s=320x240 -f lavfi -i sine=d=1 -shortest clip.mov
ffmpeg -loglevel error -f lavfi -i sine=d=1 tone.wav
ffmpeg -loglevel error -f lavfi -i testsrc=s=64x64 -frames:v 1 pic.png
echo hello > note.txt; textutil -convert rtf note.txt
printf '1\n00:00:00,000 --> 00:00:01,000\nhi\n' > subs.srt
sips -s format pdf pic.png --out doc.pdf >/dev/null
ffmpeg -loglevel error -f lavfi -i testsrc2=s=1600x900 -frames:v 1 -q:v 1 photo.jpg
ffmpeg -loglevel error -f lavfi -i testsrc=d=1:s=160x120:r=10 anim.gif
fail() { echo "FAIL $*"; exit 1; }
for t in "convert AVIF pic.png" "convert TXT pic.png" "convert MP3 tone.wav" "convert GIF clip.mov" "convert MP4 clip.mov" "convert MKV clip.mov" \
         "convert DOCX note.rtf" "convert TXT doc.pdf" "convert PNG doc.pdf" "convert DOCX doc.pdf" \
         "convert VTT subs.srt" "convert ZIP pic.png" "convert Extract pic.zip" \
         "convert WEBP pic.png" "convert JXL pic.png" "convert HEVC clip.mov" "convert AV1 clip.mov" \
         "tools Optimize pic.png" "tools Max pic.png" "tools Optimize photo.jpg" "tools Optimize anim.gif" \
         "tools Optimize clip.mov" "tools Optimize tone.wav" "tools Optimize doc.pdf" "tools Strip photo.jpg" \
         "tools Rotate doc.pdf" "tools Split doc.pdf" \
         "tools Mute clip.mov" "tools Frame clip.mov" \
         "tools Merge tone.wav tone.wav" "tools Merge clip.mov clip.mov" "tools Merge doc.pdf doc.pdf" \
         "tools Make pic.png pic.png"; do
  set -- $t; "$B" --run "$@" || fail "$t"
done
# Choice-taking tools, answered via --choice instead of the pop-up menu.
for t in "Fit|2 MB|photo.jpg" "Fit|50 KB|photo.jpg" "Fit|20 KB|pic.png" "Fit|15 KB|clip.mov" "Fit|30 KB|tone.wav" \
         "Downscale|50%|photo.jpg" "Downscale|480p|clip.mov" "Crop|1:1|photo.jpg" "Crop|1200x630|photo.jpg" \
         "Crop|16:9|clip.mov" "Crop|3:4 (iPad)|doc.pdf" "Speed|2×|clip.mov" "Normalize|−14 LUFS|tone.wav"; do
  IFS='|' read -r op choice file <<< "$t"; "$B" --run tools "$op" --choice "$choice" "$file" || fail "$t"
done
under() { test "$(stat -f%z "$1")" -le "$2" || fail "$1 is over $2 bytes"; }
test ! -e "photo under 2 MB.jpg" || fail "fit-under re-encoded a file that already fit"
test ! -e "pic under 20 KB.png" || fail "pic already fit"
under "photo under 50 KB.jpg" 50000; under "clip under 15 KB.mp4" 15000; under "tone under 30 KB.mp3" 30000
for p in "photo optimized.jpg:photo.jpg" "anim optimized.gif:anim.gif" "tone optimized.mp3:tone.wav" "pic optimized.png:pic.png"; do
  test "$(stat -f%z "${p%%:*}")" -lt "$(stat -f%z "${p#*:}")" || fail "${p%%:*} not smaller"
done
test ! -e "doc optimized.pdf" || fail "kept a PDF that got bigger"
test "$(sips -g pixelWidth "photo cropped 2.jpg" | awk '/pixelWidth/{print $2}')" = 1200 || fail "exact crop size"
test "$(sips -g pixelWidth "photo downscaled.jpg" | awk '/pixelWidth/{print $2}')" = 800 || fail "downscale 50%"
"$B" --run convert ZIP pic.png; test -f "pic 2.zip" || fail "no-overwrite"
test -d pic && echo "all ok ($T)"
