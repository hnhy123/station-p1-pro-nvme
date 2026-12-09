#!/bin/bash
# One-shot display decision at boot:
#   HDMI plugged          -> HDMI 1080p (DP untouched/off)
#   only USB-C DP plugged -> enable DP alt mode once and show it at 1080p
# The DP enable only happens after the desktop is up (never during kernel init),
# and only when HDMI is absent, to keep boot reliable.
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
until xrandr --query >/dev/null 2>&1; do sleep 1; done

if xrandr 2>/dev/null | grep -q '^HDMI-1 connected'; then
	xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
	xrandr --output DP-1 --off >/dev/null 2>&1
	exit 0
fi

[ -e /sys/class/typec/port0-partner ] || exit 0

modprobe typec_displayport 2>/dev/null
sleep 1
if [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" != "1" ]; then
	echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/unbind 2>/dev/null || true
	sleep 1
	echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/bind 2>/dev/null || true
fi
for i in $(seq 1 150); do
	if xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		exit 0
	fi
	sleep 0.2
done
