#!/usr/bin/env bash
# shot.sh <out.png>: picture of the visible test windows only (never the whole desktop)
i=0; in=(); for w in $(DISPLAY=${DISPLAY:-:1} xdotool search --name "Voices of the Void"); do
  g=$(xdotool getwindowgeometry "$w" | grep Geometry | awk '{print $2}'); [ "$g" = 960x540 ] || continue
  xwd -id "$w" -silent | ffmpeg -y -loglevel error -f image2pipe -c:v xwd -i - "/tmp/votvmp_w$i.png"; in+=(-i "/tmp/votvmp_w$i.png"); i=$((i+1)); done
if [ $i = 1 ]; then cp /tmp/votvmp_w0.png "$1"; else ffmpeg -y -loglevel error "${in[@]}" -filter_complex hstack=inputs=$i "$1"; fi
