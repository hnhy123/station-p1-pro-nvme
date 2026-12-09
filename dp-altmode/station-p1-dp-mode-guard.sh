#!/bin/bash
# Keep USB-C DP at 1920x1080 when it connects (3200x2000 breaks the link).
# Does NOT touch HDMI and does NOT change the desktop layout/primary output.
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
until xrandr --query >/dev/null 2>&1; do sleep 1; done
while true; do
	if xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
		xrandr --output DP-1 --mode 1920x1080 >/dev/null 2>&1
	fi
	sleep 2
done
