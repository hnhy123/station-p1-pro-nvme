#!/bin/bash
# fusb302 is built-in and may create the typec altmode device before udev and
# typec_displayport are available; re-binding the i2c client makes the typec bus
# re-register its devices so the displayport altmode driver binds.
# Skip when DP is already active (re-binding then is pointless and can hang).
drv=/sys/bus/i2c/drivers/typec_fusb302
client=7-0022
[ -e "$drv/$client" ] || exit 0
[ "$(cat /sys/class/extcon/extcon1/cable.0/state 2>/dev/null)" = "1" ] && exit 0
echo "$client" > "$drv/unbind" || exit 0
sleep 1
echo "$client" > "$drv/bind" || true
