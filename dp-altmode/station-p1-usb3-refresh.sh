#!/bin/bash
# The Type-C USB3 lanes are shared with DP altmode (tcphy0). After a DP
# session ends, the USB3 PHY can stay down and a USB3 device falls back to
# USB2 (480M). Re-binding the dwc3 controller (dr_mode=host) re-initialises
# the controller/PHY, and the next attach enumerates at USB3 (5G) again.
# Safe here because with dr_mode="host" there is no extcon notifier registered
# (dwc3_drd_init is only used for OTG/peripheral).
DEV=fe800000.usb
DRV=/sys/bus/platform/drivers/dwc3
EXTCON=/sys/class/extcon/extcon1

dp_state() {
	local c
	for c in "$EXTCON"/cable.*; do
		[ "$(cat "$c/name" 2>/dev/null)" = "DP" ] && { cat "$c/state"; return; }
	done
	echo 0
}

# Wait for dwc3 to be probed.
for _ in $(seq 1 60); do
	[ -e "$DRV/$DEV" ] && break
	sleep 1
done
[ -e "$DRV/$DEV" ] || exit 1

prev=$(dp_state)
while true; do
	cur=$(dp_state)
	if [ "$prev" = "1" ] && [ "$cur" != "1" ]; then
		# Let cdn-dp release the PHY first, then re-init the controller.
		sleep 2
		echo "$DEV" > "$DRV/unbind" 2>/dev/null
		sleep 1
		echo "$DEV" > "$DRV/bind" 2>/dev/null
	fi
	prev=$cur
	sleep 1
done
