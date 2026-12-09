#!/usr/bin/env python3
"""Select PipeWire default sink: HDMI > DP > analog, based on connected outputs.

Usage: station-p1-sink.py [auto|hdmi|dp|analog|status]
"""
import json
import subprocess
import sys
import time

HDMI = "alsa_output.platform-hdmi-sound"
DP = "alsa_output.platform-dp-sound"
ANALOG = "alsa_output.platform-es8388-sound"


def dump():
    try:
        return json.loads(subprocess.check_output(["pw-dump"], text=True,
                                                  stderr=subprocess.DEVNULL))
    except Exception:
        return []


def find(prefix):
    for o in dump():
        if o.get("type") != "PipeWire:Interface:Node":
            continue
        props = o.get("info", {}).get("props", {})
        name = props.get("node.name", "")
        if name.startswith(prefix):
            return o["id"], name
    return None, None


def connected(path):
    try:
        with open(path) as f:
            return f.read().strip() == "connected"
    except OSError:
        return False


def hdmi_connected():
    return connected("/sys/class/drm/card0-HDMI-A-1/status")


def dp_connected():
    return connected("/sys/class/drm/card0-DP-1/status")


def set_sink(prefix):
    nid, name = find(prefix)
    if nid is None:
        return False
    subprocess.call(["wpctl", "set-default", str(nid)])
    subprocess.call(["wpctl", "set-mute", str(nid), "0"])
    subprocess.call(["wpctl", "set-volume", str(nid), "0.9"])
    print("default sink ->", name)
    return True


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "auto"
    if arg == "hdmi":
        sys.exit(0 if set_sink(HDMI) else 1)
    if arg in ("dp", "typec", "type-c"):
        sys.exit(0 if set_sink(DP) else 1)
    if arg in ("analog", "headphone", "3.5"):
        sys.exit(0 if set_sink(ANALOG) else 1)
    if arg == "status":
        for o in dump():
            if o.get("type") != "PipeWire:Interface:Node":
                continue
            p = o.get("info", {}).get("props", {})
            if p.get("media.class") == "Audio/Sink":
                print(o["id"], p.get("node.name"))
        return
    for _ in range(20):
        if find(HDMI) or find(DP) or find(ANALOG):
            break
        time.sleep(1)
    # Display policy: HDMI wins when both are plugged, otherwise DP, else analog
    if hdmi_connected() and set_sink(HDMI):
        return
    if dp_connected() and set_sink(DP):
        return
    set_sink(ANALOG)


if __name__ == "__main__":
    main()
