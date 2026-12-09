#!/bin/bash
# Keep USB-C DP at 1920x1080 when it connects (3200x2000 breaks the link).
# Does NOT touch HDMI and does NOT change the desktop layout/primary output.
#
# IMPORTANT (2026-12-10):
# - Never DPMS-off the DP output: the Type-C DP altmode would be torn down and
#   wake cannot retrain. Blank with the X screen saver instead.
# - NEVER call xrandr while the screen is blanked (software screen saver OR
#   DPMS-off): a mode-set/query in that state deadlocks X/cdn-dp and hangs the
#   whole board. Therefore the steady-state loop only reads sysfs; it issues an
#   xrandr mode-set only when the DP state changes (attach/replug), after
#   unblanking with "xset s reset".
# - VDbus: u2phy0 otg-port must not use vcc_vbus_typec1 as phy-supply, and the
#   regulator must not be always-on, otherwise TCPM never sees vSafe0V and
#   stalls in SRC_ATTACH_WAIT (no partner, no DP).
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
DP=/sys/class/drm/card0-DP-1

# Wait for the X socket without issuing any X request.
until [ -S /tmp/.X11-unix/X0 ]; do sleep 1; done
sleep 2

# Blank with the screen saver, not DPMS. 10 min like the old setup.
xset -dpms >/dev/null 2>&1
xset s blank >/dev/null 2>&1
xset s 600 600 >/dev/null 2>&1

prev=""
tick=0
while true; do
	status=$(cat "$DP/status" 2>/dev/null)
	dpms=$(cat "$DP/dpms" 2>/dev/null)
	enabled=$(cat "$DP/enabled" 2>/dev/null)
	key="$status|$dpms|$enabled"

	if [ "$key" != "$prev" ]; then
		prev="$key"
		if [ "$status" = "connected" ] &&
		   { [ "$dpms" = "On" ] || [ "$enabled" = "disabled" ]; }; then
			# Make sure the screen saver is not holding the server, then
			# force the only safe mode for this link.
			xset s reset >/dev/null 2>&1
			xrandr --output DP-1 --mode 1920x1080 >/dev/null 2>&1
		fi
	fi

	# Re-assert "no DPMS" occasionally (desktop power manager may re-enable it).
	tick=$((tick + 1))
	if [ $((tick % 30)) -eq 0 ]; then
		xset -dpms >/dev/null 2>&1
	fi
	sleep 2
done
