#!/bin/bash
# Default display layout for Station P1 Pro:
#   DP (USB-C)  1920x1080 primary at 0,0
#   HDMI        1920x1080 to the right of DP (3840x1080 desktop)
# Layout is only applied when an output connects (or at login); later changes
# made in the desktop display settings are left alone.
export DISPLAY="${DISPLAY:-:0}"
# single instance
exec 9>/tmp/station-p1-dp-mode.lock
flock -n 9 || exit 0
layout() {
	local dp hdmi
	dp=$(xrandr 2>/dev/null | grep -c '^DP-1 connected')
	hdmi=$(xrandr 2>/dev/null | grep -c '^HDMI-1 connected')
	if [ "$dp" -ge 1 ] && [ "$hdmi" -ge 1 ]; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		xrandr --output HDMI-1 --mode 1920x1080 --right-of DP-1 >/dev/null 2>&1
	elif [ "$dp" -ge 1 ]; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
	elif [ "$hdmi" -ge 1 ]; then
		xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
	fi
}
# initial apply (login)
sleep 2
layout
prev=$(xrandr 2>/dev/null | grep -cE '^(DP-1|HDMI-1) connected')
while true; do
	cur=$(xrandr 2>/dev/null | grep -cE '^(DP-1|HDMI-1) connected')
	[ "$cur" != "$prev" ] && layout
	prev="$cur"
	sleep 3
done
