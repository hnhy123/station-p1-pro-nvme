#!/bin/bash
# fusb302 is built-in and creates the typec altmode device before udev and
# typec_displayport are available, so the driver never binds at boot.
# Re-binding the i2c client makes the typec bus re-register its devices and the
# displayport altmode driver binds, enabling DP output.
drv=/sys/bus/i2c/drivers/typec_fusb302
client=7-0022
[ -e "$drv/$client" ] || exit 0
# already bound? nothing to do
if ls /sys/bus/typec/drivers/typec_displayport/*partner* >/dev/null 2>&1; then
	exit 0
fi
echo "$client" > "$drv/unbind" || exit 0
sleep 1
echo "$client" > "$drv/bind" || true
