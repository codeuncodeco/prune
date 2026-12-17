#!/bin/zsh
# Records Prune's demo clips: GIFs for the README (docs/demo) and video for the website (site/media).
# Drives a test build of the app with scripted steps (Rehearsal.swift, RehearsalStage.swift) on
# generated sample images, and needs Node and ffmpeg. Usage: scripts/demo.sh [scene…]
#
# The clips show Prune's real default, saving to ~/Pictures/Prune. Each run writes to
# ~/Pictures/Prune/Meadow walk and removes that folder afterwards, so the script refuses
# to start if a folder by that name is already there.
set -e -o pipefail
cd "${0:A:h}/.."
command -v ffmpeg >/dev/null || { echo "Needs ffmpeg (brew install ffmpeg)."; exit 1 }
[[ -x app/.build/release/prune-cli ]] || scripts/kit.sh

output="$HOME/Pictures/Prune/Meadow walk"
[[ -e $output ]] && { echo "$output already exists. Move it away first; this script deletes that folder."; exit 1 }
caffeinate -d -w $$ &   # macOS draws nothing for windows while the display sleeps
work=$(mktemp -d)
trap 'rm -rf "$output" "$work"' EXIT
samples="$work/Meadow walk"
node scripts/demo/samples.mjs $samples >/dev/null
mkdir -p docs/demo site/media

# Window coordinates, in points, for an 880×600 window and (with More open) a 1010×600 one.
typeset -A scenes
scenes[prune]="size 880x600; wait 1; record @; wait 0.8;
  pointer -30,520; ghost $samples; move 290,430 @0.8; hover on; move 440,330 @0.6; wait 0.8;
  ghost off; hover off; open $samples; wait 1.2;
  move 714,566 @0.9; wait 0.3; click; idle; wait 0.9;
  move 230,103 @0.8; wait 1.8; cut"
scenes[compare]="size 880x600; open $samples; wait 1; again; idle; wait 1; record @; wait 0.6;
  pointer 640,470; move 230,229 @0.8; wait 0.2; click; wait 1.3;
  move 440,325 @0.6; drag 150,325 @1.1; wait 0.3; drag 750,325 @1.4; wait 0.3; drag 440,325 @0.8; wait 0.3;
  move 764,26 @0.7; click; wait 1.6; move 839,26 @0.6; click; wait 1; cut"
scenes[tweak]="size 1010x600; open $samples; name ; wait 1; again; idle; wait 1; record @; wait 0.6;
  pointer 520,420; move 958,566 @0.8; click; wait 1;
  sweep 778,911,170 78 55 @1.3; wait 0.4;
  move 865,298 @0.6; focus; wait 0.2; type walk-{n:03}; wait 0.6;
  key cmd-r; idle; wait 0.6; move 230,103 @0.8; wait 1.6; cut"

# Which frame becomes the video's poster: "end", or a frame number from the start of the clip.
typeset -A posters
posters=(prune end compare 150 tweak end)

record() {
  local name=$1 frames=$work/$1
  rm -rf "$output"
  defaults delete local.prune.rehearsal 2>/dev/null || true   # start each clip from default settings
  scripts/rehearse.sh "${${scenes[$name]//@;/$frames;}//$'\n'/ }" | grep -v '^stale=' || true
  rm -rf "$output"

  # Fill any frame the recorder missed with the one before it, so timing stays true.
  local first last previous
  first=$(ls $frames | head -1); last=$(ls $frames | tail -1)
  first=$((10#${${first#f}%.png})); last=$((10#${${last#f}%.png}))
  for i in {$first..$last}; do
    local f=$(printf "$frames/f%05d.png" $i)
    if [[ -e $f ]]; then previous=$f; else cp $previous $f; fi
  done

  # Window corners are transparent; flatten them onto the window's own background.
  local flat="color=c=0x2A1521:r=24:s=$(sips -g pixelWidth -g pixelHeight $frames/$(ls $frames | head -1) | awk '/pixel/ {print $2}' | paste -sd x -)[bg];[bg][0:v]overlay=shortest=1"
  local input=(-framerate 24 -start_number $first -i $frames/f%05d.png)

  ffmpeg -loglevel error -y $input -filter_complex "$flat,fps=20,scale=iw/2:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=256:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" docs/demo/$name.gif
  ffmpeg -loglevel error -y $input -filter_complex "$flat,format=yuv420p" -c:v libx264 -preset slow -crf 23 -tune animation -movflags +faststart -an site/media/$name.mp4
  ffmpeg -loglevel error -y $input -filter_complex "$flat,format=yuv420p" -c:v libsvtav1 -preset 5 -crf 36 -movflags +faststart -an -svtav1-params "enable-overlays=1" site/media/$name-av1.mp4 2>/dev/null

  # The poster is a lossless frame made smaller by Prune itself.
  local pick=$last
  [[ ${posters[$name]} != end ]] && pick=$((first + ${posters[$name]}))
  ffmpeg -loglevel error -y -i $(printf "$frames/f%05d.png" $pick) -filter_complex "${flat/:r=24/},format=rgb24" -frames:v 1 $work/$name.png
  app/.build/release/prune-cli --to jpeg --quality 80 --out site/media --on-conflict replace $work/$name.png >/dev/null
  echo "$name: $(du -h docs/demo/$name.gif | cut -f1) GIF, $(du -h site/media/$name.mp4 | cut -f1) H.264, $(du -h site/media/$name-av1.mp4 | cut -f1) AV1, poster $(( $(stat -f%z $work/$name.png) / 1024 )) KB PNG → $(( $(stat -f%z site/media/$name.jpg) / 1024 )) KB JPEG"
}

(( $# )) || set -- prune compare tweak
for name in "$@"; do record $name; done
