#!/bin/bash
# Force the analog headphone output path on.
# The board's jack-detect GPIO is unreliable under mainline, which leaves the
# "Headphones" DAPM pin switch off and mutes the 3.5mm output.
card=$(awk '/rockchip,es8388-codec/{print $1; exit}' /proc/asound/cards)
[ -n "$card" ] || exit 0
amixer -c "$card" sset Headphones on >/dev/null 2>&1
amixer -c "$card" sset 'Output 1 Playback Volume' 31 >/dev/null 2>&1
amixer -c "$card" sset 'Output 2 Playback Volume' 31 >/dev/null 2>&1
exit 0
