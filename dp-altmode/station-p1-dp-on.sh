#!/bin/bash
# Manually enable USB-C DP output.
# WARNING: on some USB-C->DP adapters cdn-dp link training can hang the kernel.
# If the board stops responding, power-cycle it (12V).
modprobe typec_displayport 2>/dev/null
sleep 2
if [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" != "1" ]; then
	echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/unbind 2>/dev/null || true
	sleep 1
	echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/bind 2>/dev/null || true
fi

# Beat the desktop's automatic 3200x2000 mode: the moment the connector shows up
# force 1920x1080, otherwise link training fails and the connector drops.
export DISPLAY="${DISPLAY:-:0}"
if [ -z "${XAUTHORITY:-}" ] && [ -e /var/run/lightdm/root/:0 ]; then
	export XAUTHORITY=/var/run/lightdm/root/:0
fi
set1080=0
for i in $(seq 1 100); do
	if xrandr 2>/dev/null | grep -q '^DP-1 connected'; then
		xrandr --output DP-1 --mode 1920x1080 --primary --pos 0x0 >/dev/null 2>&1
		set1080=1
		break
	fi
	sleep 0.2
done

sleep 2
if [ "$(cat /sys/class/drm/card0-DP-1/status 2>/dev/null)" = "connected" ]; then
	echo "DP 已连接，输出 1920x1080"
else
	echo "DP 未连接：请重新插拔 USB-C，或断电重试"
fi
read -r -p "按回车关闭..." _
