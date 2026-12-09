#!/bin/bash
# The Type-C USB3 lanes are shared with DP altmode (tcphy0). After a DP
# session ends, the USB3 PHY can stay down and a USB3 device falls back to
# USB2 (480M). Re-binding the dwc3 controller (dr_mode=host) re-initialises
# the controller/PHY, and the next attach enumerates at USB3 (5G) again.
# Safe here because with dr_mode="host" there is no extcon notifier registered.
#
# This script is run once per extcon uevent (udev) and at boot; it only acts on
# a DP 1 -> 0 transition, tracked in /run.
DEV=fe800000.usb
DRV=/sys/bus/platform/drivers/dwc3
EXTCON=/sys/class/extcon/extcon1
STATE=/run/station-p1-usb3-dp

dp_state() {
	local c
	for c in "$EXTCON"/cable.*; do
		[ "$(cat "$c/name" 2>/dev/null)" = "DP" ] && { cat "$c/state"; return; }
	done
	echo 0
}

cur=$(dp_state)
prev=$(cat "$STATE" 2>/dev/null)
mkdir -p /run
echo "$cur" > "$STATE" 2>/dev/null

# Only on DP disconnect, and only if the controller exists.
[ "$prev" = "1" ] && [ "$cur" != "1" ] || exit 0
[ -e "$DRV/$DEV" ] || exit 0

# Let cdn-dp release the PHY first, then re-init the controller.
sleep 2
echo "$DEV" > "$DRV/unbind" 2>/dev/null
sleep 1
echo "$DEV" > "$DRV/bind" 2>/dev/null
