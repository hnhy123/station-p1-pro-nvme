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

enable_dp() {
	(
		modprobe typec_displayport 2>/dev/null
		sleep 1
		if [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" != "1" ]; then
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
	) &
}

prev_partner=0
while true; do
	if xrandr 2>/dev/null | grep -q '^HDMI-1 connected'; then
		xrandr --output HDMI-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		xrandr --output DP-1 --off >/dev/null 2>&1
	elif [ -e /sys/class/typec/port0-partner ]; then
		# only on a fresh plug: try to enable DP alt mode once
		if [ "$prev_partner" -eq 0 ] && [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" != "1" ]; then
			enable_dp
		fi
		if xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
			xrandr --output HDMI-1 --off >/dev/null 2>&1
		fi
	fi
	[ -e /sys/class/typec/port0-partner ] && prev_partner=1 || prev_partner=0
	sleep 1
done
