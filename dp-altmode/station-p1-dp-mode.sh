#!/bin/bash
# The monitor's preferred 3200x2000@60 (419MHz pixel clock) is too much for the
# RK3399 Type-C DP link: link training fails and the connector drops (garbled
# picture / black screen).  Keep the output at 1920x1080, which is stable.
# Runs from the XFCE autostart; watches for reconnects too.
export DISPLAY="${DISPLAY:-:0}"
last=""
while true; do
	cur=$(xrandr 2>/dev/null | awk '/^DP-1 connected/{for(i=1;i<=NF;i++) if ($i ~ /^[0-9]+x[0-9]+\+/) {print $i; exit}}')
	if [ -n "$cur" ]; then
		w=${cur%%x*}
		if [ "$w" -gt 2560 ] 2>/dev/null; then
			xrandr --output DP-1 --mode 1920x1080 --primary >/dev/null 2>&1
		fi
	fi
	sleep 3
done
