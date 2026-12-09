#!/bin/bash
# Manually enable USB-C DP output.
# WARNING: on some USB-C->DP adapters cdn-dp link training can hang the kernel.
# If the board stops responding, power-cycle it (12V).
modprobe typec_displayport 2>/dev/null
sleep 2
if [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" = "1" ]; then
	echo "DP 已连接"
	exit 0
fi
echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/unbind 2>/dev/null || true
sleep 1
echo 7-0022 > /sys/bus/i2c/drivers/typec_fusb302/bind 2>/dev/null || true
sleep 3
if [ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" = "1" ]; then
	echo "DP 已连接"
else
	echo "DP 未连接：请重新插拔 USB-C，或断电重试"
fi
read -r -p "按回车关闭..." _
