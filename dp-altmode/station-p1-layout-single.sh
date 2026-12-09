#!/bin/bash
# Display policy for Station P1 Pro:
#   - both HDMI and USB-C DP plugged  -> HDMI wins (DP output turned off)
#   - only one plugged                -> that one shows
#   - active output unplugged         -> the other takes over
#   - DP alone is enabled automatically (altmode driver is not loaded at boot for
#     stability); output is forced to 1920x1080 because 3200x2000 breaks the link.
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
until xrandr --query >/dev/null 2>&1; do sleep 1; done

partner() {
	[ -e /sys/class/typec/port0-partner ]
}
dp_active() {
	[ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" = "1" ]
}
enable_dp() {
	[ -e /tmp/.dp-enabling ] && return
	touch /tmp/.dp-enabling
	(
		modprobe typec_displayport 2>/dev/null
		sleep 1
		if ! dp_active; then
			echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/unbind 2>/dev/null
			sleep 1
			echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/bind 2>/dev/null
		fi
		for i in $(seq 1 100); do
			if xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
				xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
				break
			fi
			sleep 0.2
		done
		rm -f /tmp/.dp-enabling
	) &
}
hdmi_on() {
	xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
	xrandr --output DP-1 --off >/dev/null 2>&1
}
dp_on() {
	xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
	xrandr --output HDMI-1 --off >/dev/null 2>&1
}

while true; do
	hdmi=0; dp=0
	xrandr 2>/dev/null | grep -q '^HDMI-1 connected' && hdmi=1
	xrandr 2>/dev/null | grep -q '^DP-1 connected' && dp=1
	if [ "$hdmi" -eq 1 ]; then
		hdmi_on
	elif partner; then
		if ! dp_active; then
			now=$(date +%s)
			last=$(cat /tmp/.dp-last 2>/dev/null || echo 0)
			if [ $((now - last)) -ge 8 ]; then
				echo "$now" > /tmp/.dp-last
				enable_dp
			fi
		fi
		if [ "$dp" -eq 1 ]; then
			dp_on
		fi
	fi
	sleep 1
done
