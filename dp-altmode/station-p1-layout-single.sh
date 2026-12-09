#!/bin/bash
# Single-output policy: only one of DP-1 / HDMI-1 is enabled at a time.
# The output that is already active stays; when it is unplugged the other takes
# over. At boot DP has priority. Mode is 1920x1080 (3200x2000 breaks the link).
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
until xrandr --query >/dev/null 2>&1; do sleep 1; done
active=""
apply() {
	case "$1" in
		DP-1) xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		      xrandr --output HDMI-1 --off >/dev/null 2>&1 ;;
		HDMI-1) xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		        xrandr --output DP-1 --off >/dev/null 2>&1 ;;
	esac
}
while true; do
	dp=0; hdmi=0
	xrandr 2>/dev/null | grep -q '^DP-1 connected' && dp=1
	xrandr 2>/dev/null | grep -q '^HDMI-1 connected' && hdmi=1
	if [ -n "$active" ]; then
		[ "$active" = "DP-1" ] && [ "$dp" -eq 0 ] && active=""
		[ "$active" = "HDMI-1" ] && [ "$hdmi" -eq 0 ] && active=""
	fi
	if [ -z "$active" ]; then
		if [ "$dp" -eq 1 ]; then active=DP-1
		elif [ "$hdmi" -eq 1 ]; then active=HDMI-1; fi
	fi
	[ -n "$active" ] && apply "$active"
	sleep 3
done
