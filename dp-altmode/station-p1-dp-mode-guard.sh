#!/bin/bash
# Keep USB-C DP at 1920x1080 when it connects (3200x2000 breaks the link).
# Does NOT touch HDMI and does NOT change the desktop layout/primary output.
#
# Two states must be told apart:
#   idle blank : status=connected dpms=Off enabled=enabled   -> DO NOT call xrandr
#                (mode-set on a DPMS-off CRTC deadlocks X/cdn-dp, hangs the box)
#   replug/off : status=connected dpms=Off enabled=disabled  -> mode-set needed
#                (this is what lights DP again after unplug/replug)
# So: set the mode when connected AND (dpms==On OR enabled==disabled).
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
DP=/sys/class/drm/card0-DP-1

# Wait for the X socket without issuing any X request.
until [ -S /tmp/.X11-unix/X0 ]; do sleep 1; done
sleep 2

while true; do
	status=$(cat "$DP/status" 2>/dev/null)
	dpms=$(cat "$DP/dpms" 2>/dev/null)
	enabled=$(cat "$DP/enabled" 2>/dev/null)
	if [ "$status" = "connected" ] &&
	   { [ "$dpms" = "On" ] || [ "$enabled" = "disabled" ]; }; then
		xrandr --output DP-1 --mode 1920x1080 >/dev/null 2>&1
	fi
	sleep 2
done
