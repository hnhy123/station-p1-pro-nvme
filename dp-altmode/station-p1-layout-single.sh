#!/bin/bash
# Display output policy (safe mode):
#   - HDMI connected  -> HDMI 1920x1080 primary, DP output off
#   - only DP connected (already enabled manually) -> DP 1920x1080 primary
# Never loads/rebinds the Type-C DP driver here: doing that automatically can
# hang the kernel with some USB-C->DP adapters. Use the desktop icon
# "启用 USB-C DP" when you want DP.
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
until xrandr --query >/dev/null 2>&1; do sleep 1; done
while true; do
	if xrandr 2>/dev/null | grep -q '^HDMI-1 connected'; then
		xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		xrandr --output DP-1 --off >/dev/null 2>&1
	elif xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		xrandr --output HDMI-1 --off >/dev/null 2>&1
	fi
	sleep 1
done
