#!/usr/bin/env bash
# =============================================================================
#  最终封版（不超频版） install.sh — Station P1 Pro (ROC-RK3399-PC Pro) 一键安装
#
#  适用：重烧 Armbian 固件并第一次开机后，执行本脚本，重启即得到全部功能：
#    - M.2 NVMe 启动（自编译 U-Boot）+ PCIe x2 (2.5GT/s)
#    - CPU 默认频率：A72 1.8GHz / A53 1.416GHz（DTB 内置）
#    - 开机跑码（关闭 plymouth 图形启动，显示内核日志）
#    - Type-C DP 输出（固定 1920x1080）+ DP 退出后 USB3 恢复
#    - 音频：3.5mm 耳机 / HDMI / Type-C DP + 电源键关机
#    - WiFi 5G DFS（默认监管域 US）
#    - 视频硬解：rkvdec/hantro、VA-API、mpv、Chromium、GStreamer
#    - B 站：no-AV1 扩展 + 「播放B站」桌面图标（mpv + yt-dlp）
#    - mpv 音量记忆
#    - 「切换启动设备」「CPU 性能模式」桌面工具
#    - 关键包 apt 锁定（防止升级覆盖）
#
#  用法：
#    sudo ./install.sh
#    WIFI_REGCOUNTRY=CN sudo ./install.sh        # 可选：改用其它监管域
#
#  本脚本面向全新烧录的系统，不做任何备份/回滚。
# =============================================================================
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE"
FILES="$HERE/files"

DTB_NAME="rk3399-roc-pc-plus-nvme.dtb"
DTB_SRC="$FILES/rk3399-roc-pc-plus-nvme.dtb"
VAAPI_SO="$FILES/v4l2_request_drv_video.so"
VAAPI_DST="/usr/lib/aarch64-linux-gnu/dri/v4l2_request_drv_video.so"
FIT="$FILES/u-boot-nvme-ext.itb"
BOOT_DTB="/boot/$DTB_NAME"
CONF="/boot/extlinux/extlinux.conf"
CMA_MB=280
WIFI_REGCOUNTRY="${WIFI_REGCOUNTRY:-US}"
BOOT_TARGETS="mmc1 nvme0 mmc0 usb0 pxe dhcp sf0"
UBOOT_SECTOR=16384
BILI_EXT="/usr/local/share/bili-noav1"

info() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

# ------------------------------------------------------------------ 预检
[ "$(id -u)" -eq 0 ] || die "请用 root 运行：sudo ./install.sh"
[ -f "$DTB_SRC" ] || die "缺少 $DTB_SRC"
[ -f "$VAAPI_SO" ] || die "缺少 $VAAPI_SO"
[ -f "$FIT" ] || die "缺少 $FIT"
[ -f "$CONF" ] || die "找不到 $CONF（不是 Armbian extlinux 布局）"

model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || true)
case "$model" in
	*RK3399*) : ;;
	*) die "不是预期的 RK3399 板子（model=${model:-unknown}）" ;;
esac
info "board: $model"

# ------------------------------------------------------------------ 1. 依赖包
info "安装依赖包"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq || warn "apt-get update 失败，继续尝试安装"
apt-get install -y -qq \
	gstreamer1.0-tools gstreamer1.0-plugins-bad gstreamer1.0-plugins-good \
	gstreamer1.0-libav vainfo ffmpeg yt-dlp zenity mpv \
	alsa-utils x11-xserver-utils iw wireless-regdb pipewire-bin \
	bluez blueman rfkill \
	|| die "依赖包安装失败，请检查网络/软件源后重跑"
info "依赖包就绪"
systemctl enable bluetooth.service >/dev/null 2>&1 || true

# ------------------------------------------------------------------ 2. DTB + extlinux
info "安装默认频率 DTB（A72 1.8GHz / A53 1.416GHz，PCIe x2，WiFi，DP，音频，电源键）"
install -m 644 "$DTB_SRC" "$BOOT_DTB"
install -d -m 0755 /boot/dtb/rockchip
install -m 644 "$DTB_SRC" "/boot/dtb/rockchip/$DTB_NAME"

info "配置 extlinux：fdt + 开机跑码 + cma=${CMA_MB}M"
python3 - "$CONF" "$BOOT_DTB" "$CMA_MB" <<'PY'
import sys

p, fdt, cma = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(p, encoding="utf-8").read().splitlines()
out, has_fdt, has_append = [], False, False
for ln in lines:
    s = ln.strip()
    if s.startswith("fdt "):
        ln = "  fdt " + fdt
        has_fdt = True
    elif s.startswith("append "):
        parts = [x for x in s.split()[1:]
                 if x not in ("splash", "plymouth.ignore-serial-consoles")
                 and not x.startswith("cma=")]
        if "plymouth.enable=0" not in parts:
            parts.append("plymouth.enable=0")
        parts.append("cma=%sM" % cma)
        ln = "  append " + " ".join(parts)
        has_append = True
    out.append(ln)

if not has_append:
    raise SystemExit("extlinux.conf 里没有 append 行")

if not has_fdt:
    result, inserted = [], False
    for ln in out:
        result.append(ln)
        if not inserted and ln.strip().startswith("initrd "):
            result.append("  fdt " + fdt)
            inserted = True
    if not inserted:
        result = []
        for ln in out:
            if not inserted and ln.strip().startswith("append "):
                result.append("  fdt " + fdt)
                inserted = True
            result.append(ln)
    if not inserted:
        raise SystemExit("无法插入 fdt 行")
    out = result

open(p, "w", encoding="utf-8").write("\n".join(out) + "\n")
PY
grep -q "fdt $BOOT_DTB" "$CONF" || die "extlinux fdt 写入失败"
grep -q "plymouth.enable=0" "$CONF" || die "跑码参数写入失败"
grep -q "cma=${CMA_MB}M" "$CONF" || die "CMA 参数写入失败"
info "extlinux 就绪"

# ------------------------------------------------------------------ 3. 音频 / 电源键
info "安装音频修复（3.5mm 耳机开关 + HDMI/DP/模拟默认输出）"
install -d -m 0755 /usr/local/bin

cat > /usr/local/bin/station-p1-audio-fix.sh <<'EOF'
#!/bin/bash
# Force the analog headphone output path on.
# The board's jack-detect GPIO is unreliable under mainline, which leaves the
# "Headphones" DAPM pin switch off and mutes the 3.5mm output.
card=$(awk '/rockchip,es8388-codec/{print $1; exit}' /proc/asound/cards)
[ -n "$card" ] || exit 0
amixer -c "$card" sset Headphones on >/dev/null 2>&1
amixer -c "$card" sset 'Output 1 Playback Volume' 31 >/dev/null 2>&1
amixer -c "$card" sset 'Output 2 Playback Volume' 31 >/dev/null 2>&1
exit 0
EOF
chmod 0755 /usr/local/bin/station-p1-audio-fix.sh

cat > /usr/local/bin/station-p1-sink.py <<'EOF'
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
EOF
chmod 0755 /usr/local/bin/station-p1-sink.py

cat > /usr/local/bin/audio-output.sh <<'EOF'
#!/bin/bash
# 切换默认音频输出：hdmi / dp / analog / status
exec /usr/bin/python3 /usr/local/bin/station-p1-sink.py "${1:-auto}"
EOF
chmod 0755 /usr/local/bin/audio-output.sh

cat > /etc/systemd/system/station-p1-audio.service <<'EOF'
[Unit]
Description=Station P1 Pro audio path fix (analog headphone switch)
After=sound.target alsa-restore.service
Wants=alsa-restore.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/station-p1-audio-fix.sh

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now station-p1-audio.service >/dev/null 2>&1 || warn "station-p1-audio.service 启动失败（开机时会重试）"

while IFS= read -r home; do
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/.config/autostart"
	cat > "$home/.config/autostart/station-p1-sink.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Station P1 Pro audio sink
Exec=/usr/bin/python3 /usr/local/bin/station-p1-sink.py
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
	chown "$u:$u" "$home/.config/autostart/station-p1-sink.desktop"
done < <(find /home -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
info "音频修复完成（电源键节点在 DTB 内）"

# ------------------------------------------------------------------ 4. Type-C DP / USB3
info "安装 Type-C DP 支持（开机 1920x1080，HDMI 行为不变）"

cat > /usr/local/bin/station-p1-dp-fix.sh <<'EOF'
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
EOF
chmod 0755 /usr/local/bin/station-p1-dp-fix.sh

cat > /usr/local/bin/station-p1-dp-mode-guard.sh <<'EOF'
#!/bin/bash
# Keep USB-C DP at 1920x1080 when it connects (3200x2000 breaks the link).
# Does NOT touch HDMI and does NOT change the desktop layout/primary output.
#
# IMPORTANT:
# - Never DPMS-off the DP output: the Type-C DP altmode would be torn down and
#   wake cannot retrain. Blank with the X screen saver instead.
# - NEVER call xrandr while the screen is blanked (software screen saver OR
#   DPMS-off): a mode-set/query in that state deadlocks X/cdn-dp and hangs the
#   whole board. The steady-state loop only reads sysfs; it issues an xrandr
#   mode-set only when the DP state changes, after unblanking.
# - VBUS: u2phy0 otg-port must not use vcc_vbus_typec1 as phy-supply, and the
#   regulator must not be always-on, otherwise TCPM never sees vSafe0V and
#   stalls in SRC_ATTACH_WAIT (no partner, no DP).
export DISPLAY=:0
export XAUTHORITY=/var/run/lightdm/root/:0
DP=/sys/class/drm/card0-DP-1

# Wait for the X socket without issuing any X request.
until [ -S /tmp/.X11-unix/X0 ]; do sleep 1; done
sleep 2

# Blank with the screen saver, not DPMS. 10 min like the old setup.
xset -dpms >/dev/null 2>&1
xset s blank >/dev/null 2>&1
xset s 600 600 >/dev/null 2>&1

prev=""
tick=0
while true; do
	status=$(cat "$DP/status" 2>/dev/null)
	dpms=$(cat "$DP/dpms" 2>/dev/null)
	enabled=$(cat "$DP/enabled" 2>/dev/null)
	key="$status|$dpms|$enabled"

	if [ "$key" != "$prev" ]; then
		prev="$key"
		if [ "$status" = "connected" ] &&
		   { [ "$dpms" = "On" ] || [ "$enabled" = "disabled" ]; }; then
			xset s reset >/dev/null 2>&1
			xrandr --output DP-1 --mode 1920x1080 >/dev/null 2>&1
		fi
	fi

	tick=$((tick + 1))
	if [ $((tick % 30)) -eq 0 ]; then
		xset -dpms >/dev/null 2>&1
	fi
	sleep 2
done
EOF
chmod 0755 /usr/local/bin/station-p1-dp-mode-guard.sh

cat > /usr/local/bin/station-p1-usb3-refresh.sh <<'EOF'
#!/bin/bash
# The Type-C USB3 lanes are shared with DP altmode (tcphy0). After a DP
# session ends, the USB3 PHY can stay down and a USB3 device falls back to
# USB2 (480M). Re-binding the dwc3 controller (dr_mode=host) re-initialises the
# controller/PHY, and the next attach enumerates at USB3 (5G) again.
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
EOF
chmod 0755 /usr/local/bin/station-p1-usb3-refresh.sh

cat > /etc/systemd/system/station-p1-layout.service <<'EOF'
[Unit]
Description=Station P1 Pro DP mode guard (1920x1080 only)
After=graphical.target display-manager.service

[Service]
Type=simple
ExecStart=/usr/local/bin/station-p1-dp-mode-guard.sh
Restart=always
RestartSec=5

[Install]
WantedBy=graphical.target
EOF

cat > /etc/systemd/system/station-p1-dp.service <<'EOF'
[Unit]
Description=Station P1 Pro Type-C DP alt mode (after boot)
After=multi-user.target
ConditionPathExists=/sys/bus/i2c/drivers/typec_fusb302

[Service]
Type=oneshot
ExecStartPre=/sbin/modprobe typec_displayport
ExecStart=/usr/local/bin/station-p1-dp-fix.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/station-p1-usb3-refresh.service <<'EOF'
[Unit]
Description=Station P1 Pro USB3 refresh after a DP session
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/station-p1-usb3-refresh.sh

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/udev/rules.d/99-station-p1-usb3-refresh.rules <<'EOF'
# Run the USB3 refresh once on every Type-C extcon state change.
# The script itself only acts on a DP 1->0 transition.
ACTION=="change", SUBSYSTEM=="extcon", TAG+="systemd", ENV{SYSTEMD_WANTS}+="station-p1-usb3-refresh.service"
EOF

cat > /etc/modprobe.d/blacklist-typec-dp.conf <<'EOF'
# Loaded after boot by station-p1-dp.service instead of during kernel init.
# Entering DP alt mode while the kernel is still bringing up DRM can hang the
# cdn-dp link training on some USB-C->DP adapters.
blacklist typec_displayport
EOF

systemctl daemon-reload
udevadm control --reload-rules 2>/dev/null || true
systemctl enable station-p1-dp.service station-p1-layout.service \
	station-p1-usb3-refresh.service >/dev/null 2>&1 || warn "DP 服务启用失败"
info "Type-C DP / USB3 配置完成"

# ------------------------------------------------------------------ 5. WiFi 监管域
info "WiFi 监管域 -> $WIFI_REGCOUNTRY（5G DFS 信道参与扫描）"
printf 'WIFI_REGDOM=%s\n' "$WIFI_REGCOUNTRY" > /etc/default/wifi-regdom
cat > /etc/systemd/system/wifi-regdom.service <<'EOF'
[Unit]
Description=Set WiFi regulatory domain
After=network.target

[Service]
Type=oneshot
EnvironmentFile=-/etc/default/wifi-regdom
ExecStart=/bin/sh -c "exec /usr/sbin/iw reg set ${WIFI_REGDOM:-00}"
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now wifi-regdom.service >/dev/null 2>&1 || warn "wifi-regdom.service 启动失败"
iw reg set "$WIFI_REGCOUNTRY" 2>/dev/null || true

# ------------------------------------------------------------------ 6. B 站播放
info "安装「播放B站」（mpv + yt-dlp，HEVC 优先硬解 + no-AV1 扩展）"
cat > /usr/local/bin/play-bilibili.sh <<'EOF'
#!/bin/bash
# 用 mpv 播放 B 站链接：yt-dlp 自动选流（HEVC 优先、AVC 兜底），VA-API 硬解。
# 有 ~/bilibili-cookies.txt 时自动带上（用于 1080p）。
URL="${1:-}"
if [ -z "$URL" ]; then
	URL=$(zenity --entry --title="播放 B 站" --text="粘贴 B 站视频链接：" --width=520 2>/dev/null) || exit 0
fi
[ -n "$URL" ] || exit 0
FMT="bestvideo[vcodec^=hvc1]+bestaudio/bestvideo[vcodec^=avc1]+bestaudio/best"
COOKIE="$HOME/bilibili-cookies.txt"
if [ -f "$COOKIE" ]; then
	exec mpv --ytdl-format="$FMT" --ytdl-raw-options="cookies=$COOKIE" "$URL"
else
	exec mpv --ytdl-format="$FMT" "$URL"
fi
EOF
chmod 0755 /usr/local/bin/play-bilibili.sh

install -d -m 0755 /usr/local/share/applications
cat > /usr/local/share/applications/play-bilibili.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=播放B站
Comment=用 mpv 硬解播放 B 站视频（yt-dlp 自动选 HEVC/AVC）
Exec=/usr/local/bin/play-bilibili.sh
Icon=mpv
Terminal=false
Categories=AudioVideo;Player;
EOF

install -d -m 0755 "$BILI_EXT"
cat > "$BILI_EXT/manifest.json" <<'EOF'
{
  "manifest_version": 3,
  "name": "Bilibili no AV1",
  "version": "1.0",
  "description": "Report AV1 as unsupported so Bilibili serves AVC/HEVC (hardware-decoded on RK3399).",
  "content_scripts": [
    {
      "matches": ["*://*.bilibili.com/*"],
      "js": ["noav1.js"],
      "run_at": "document_start",
      "world": "MAIN"
    }
  ]
}
EOF
cat > "$BILI_EXT/noav1.js" <<'EOF'
(() => {
  const isAV1 = (s) => typeof s === "string" && /av01|av1/i.test(s);
  try {
    const orig = MediaSource.isTypeSupported.bind(MediaSource);
    MediaSource.isTypeSupported = (t) => (isAV1(t) ? false : orig(t));
  } catch (e) {}
  try {
    const origCan = HTMLMediaElement.prototype.canPlayType;
    HTMLMediaElement.prototype.canPlayType = function (t) {
      return isAV1(t) ? "" : origCan.call(this, t);
    };
  } catch (e) {}
  try {
    if (navigator.mediaCapabilities) {
      const origDI = navigator.mediaCapabilities.decodingInfo.bind(navigator.mediaCapabilities);
      navigator.mediaCapabilities.decodingInfo = (cfg) => {
        try { if (isAV1(JSON.stringify(cfg))) return Promise.resolve({supported:false, smooth:false, powerEfficient:false}); } catch (e) {}
        return origDI(cfg);
      };
    }
  } catch (e) {}
})();
EOF

while IFS= read -r home; do
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/Desktop"
	cp /usr/local/share/applications/play-bilibili.desktop "$home/Desktop/播放B站.desktop"
	chmod 0755 "$home/Desktop/播放B站.desktop"
	chown "$u:$u" "$home/Desktop/播放B站.desktop"
done < <(find /home -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
info "「播放B站」安装完成"

# ------------------------------------------------------------------ 7. 启动切换 / CPU 性能
info "安装「切换启动设备」「CPU 性能模式」桌面工具"
install -d -m 0755 /usr/local/lib/switch-boot /usr/local/share/switch-boot

cat > /usr/local/lib/switch-boot/uboot_env.py <<'EOF'
#!/usr/bin/env python3
"""读写 RK3399（Station P1 Pro）SPI flash 里的 U-Boot 环境变量。

布局由 Armbian 的 U-Boot 决定：
    SPI NOR /dev/mtd0，env 位于 0x3F8000，大小 0x8000（32 KiB）
格式：u32 CRC32(LE) + 0x7FFC 字节的 "key=value\\0..." 数据。

用法：
    uboot_env.py get KEY
    uboot_env.py dump
    uboot_env.py set KEY VALUE [KEY VALUE ...]
"""
import argparse
import os
import struct
import sys
import zlib

ENV_DEV = "/dev/mtdblock0"
ENV_OFF = 0x3F8000
ENV_SIZE = 0x8000
DEFAULT_TEXT = "/usr/local/share/switch-boot/default-env.txt"


def read_blob():
    with open(ENV_DEV, "rb", buffering=0) as f:
        f.seek(ENV_OFF)
        return f.read(ENV_SIZE)


def parse(blob):
    """返回 key=value 列表；CRC 不对返回 None。"""
    if len(blob) != ENV_SIZE:
        return None
    crc, = struct.unpack("<I", blob[:4])
    body = blob[4:]
    if (zlib.crc32(body) & 0xFFFFFFFF) != crc:
        return None
    items = []
    for part in body.split(b"\0"):
        if not part:
            break
        items.append(part.decode("utf-8", "replace"))
    return items


def load():
    items = parse(read_blob())
    if items is None:
        if not os.path.exists(DEFAULT_TEXT):
            sys.exit("环境变量区无效，且缺少默认值文件 %s" % DEFAULT_TEXT)
        items = []
        with open(DEFAULT_TEXT, encoding="utf-8") as f:
            for line in f:
                line = line.rstrip("\n")
                if "=" in line:
                    items.append(line)
        sys.stderr.write("SPI 里的 U-Boot 环境无效，使用内置默认值重建\n")
    return items


def build(items):
    body = b"".join(x.encode() + b"\0" for x in items) + b"\0"
    if len(body) > ENV_SIZE - 4:
        sys.exit("环境变量太大")
    body = body + b"\0" * (ENV_SIZE - 4 - len(body))
    crc = zlib.crc32(body) & 0xFFFFFFFF
    return struct.pack("<I", crc) + body


def write(blob):
    with open(ENV_DEV, "r+b", buffering=0) as f:
        f.seek(ENV_OFF)
        f.write(blob)
        f.flush()
        os.fsync(f.fileno())


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("get")
    g.add_argument("key")
    sub.add_parser("dump")
    s = sub.add_parser("set")
    s.add_argument("pairs", nargs="+")
    a = ap.parse_args()

    items = load()

    if a.cmd == "get":
        for x in items:
            if x.startswith(a.key + "="):
                print(x.split("=", 1)[1])
                return
        sys.exit(1)

    if a.cmd == "dump":
        print("\n".join(items))
        return

    if len(a.pairs) % 2:
        sys.exit("set 需要 KEY VALUE 成对出现")
    for i in range(0, len(a.pairs), 2):
        k, v = a.pairs[i], a.pairs[i + 1]
        for idx, x in enumerate(items):
            if x.startswith(k + "="):
                items[idx] = "%s=%s" % (k, v)
                break
        else:
            items.append("%s=%s" % (k, v))
    write(build(items))


if __name__ == "__main__":
    main()
EOF
chmod 0755 /usr/local/lib/switch-boot/uboot_env.py

cat > /usr/local/share/switch-boot/default-env.txt <<'EOF'
altbootcmd=setenv boot_syslinux_conf extlinux/extlinux-rollback.conf;run distro_bootcmd
arch=arm
baudrate=1500000
board=roc-pc-rk3399
board_name=roc-pc-rk3399
boot_a_script=load ${devtype} ${devnum}:${distro_bootpart} ${scriptaddr} ${prefix}${script}; source ${scriptaddr}
boot_efi_binary=load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} efi/boot/bootaa64.efi; if fdt addr -q ${fdt_addr_r}; then bootefi ${kernel_addr_r} ${fdt_addr_r};else bootefi ${kernel_addr_r} ${fdtcontroladdr};fi
boot_efi_bootmgr=if fdt addr -q ${fdt_addr_r}; then bootefi bootmgr ${fdt_addr_r};else bootefi bootmgr;fi
boot_extlinux=sysboot ${devtype} ${devnum}:${distro_bootpart} any ${scriptaddr} ${prefix}${boot_syslinux_conf}
boot_net_usb_start=usb start
boot_pci_enum=pci enum
boot_prefixes=/ /boot/
boot_script_dhcp=boot.scr.uimg
boot_scripts=boot.scr.uimg boot.scr
boot_syslinux_conf=extlinux/extlinux.conf
boot_targets=mmc1 nvme0 mmc0 usb0 pxe dhcp sf0
bootcmd=run distro_bootcmd
bootcmd_dhcp=devtype=dhcp; run boot_net_usb_start; run boot_pci_enum; if dhcp ${scriptaddr} ${boot_script_dhcp}; then source ${scriptaddr}; fi;setenv efi_fdtfile ${fdtfile}; setenv efi_old_vci ${bootp_vci};setenv efi_old_arch ${bootp_arch};setenv bootp_vci PXEClient:Arch:00011:UNDI:003000;setenv bootp_arch 0xb;if dhcp ${kernel_addr_r}; then tftpboot ${fdt_addr_r} dtb/${efi_fdtfile};if fdt addr -q ${fdt_addr_r}; then bootefi ${kernel_addr_r} ${fdt_addr_r}; else bootefi ${kernel_addr_r} ${fdtcontroladdr};fi;fi;setenv bootp_vci ${efi_old_vci};setenv bootp_arch ${efi_old_arch};setenv efi_fdtfile;setenv efi_old_arch;setenv efi_old_vci;
bootcmd_mmc0=devnum=0; run mmc_boot
bootcmd_mmc1=devnum=1; run mmc_boot
bootcmd_nvme0=devnum=0; run nvme_boot
bootcmd_pxe=run boot_net_usb_start; run boot_pci_enum; dhcp; if pxe get; then pxe boot; fi
bootcmd_sf0=busnum=0; run sf_boot
bootcmd_usb0=devnum=0; run usb_boot
bootdelay=2
cpu=armv8
distro_bootcmd=setenv nvme_need_init; for target in ${boot_targets}; do run bootcmd_${target}; done
efi_dtb_prefixes=/ /dtb/ /dtb/current/
fdt_addr_r=0x01f00000
fdtfile=rockchip/rk3399-roc-pc.dtb
fdtoverlay_addr_r=0x02000000
kernel_addr_r=0x02080000
kernel_comp_addr_r=0x08000000
kernel_comp_size=0x2000000
load_efi_dtb=load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr_r} ${prefix}${efi_fdtfile}
loadaddr=0x800800
mmc_boot=if mmc dev ${devnum}; then devtype=mmc; run scan_dev_for_boot_part; fi
nvme_boot=run boot_pci_enum; run nvme_init; if nvme dev ${devnum}; then devtype=nvme; run scan_dev_for_boot_part; fi
nvme_init=if ${nvme_need_init}; then setenv nvme_need_init false; nvme scan; fi
partitions=uuid_disk=${uuid_gpt_disk};name=loader1,start=32K,size=4000K,uuid=${uuid_gpt_loader1};name=loader2,start=8MB,size=4MB,uuid=${uuid_gpt_loader2};name=trust,size=4M,uuid=${uuid_gpt_atf};name=boot,size=112M,bootable,uuid=${uuid_gpt_boot};name=rootfs,size=-,uuid=B921B045-1DF0-41C3-AF44-4C6F280D3FAE;
pxefile_addr_r=0x00600000
ramdisk_addr_r=0x06000000
scan_dev_for_boot=echo Scanning ${devtype} ${devnum}:${distro_bootpart}...; for prefix in ${boot_prefixes}; do run scan_dev_for_extlinux; run scan_dev_for_scripts; done;run scan_dev_for_efi;
scan_dev_for_boot_part=part list ${devtype} ${devnum} -bootable devplist; env exists devplist || setenv devplist 1; for distro_bootpart in ${devplist}; do if fstype ${devtype} ${devnum}:${distro_bootpart} bootfstype; then run scan_dev_for_boot; fi; done; setenv devplist
scan_dev_for_efi=setenv efi_fdtfile ${fdtfile}; for prefix in ${efi_dtb_prefixes}; do if test -e ${devtype} ${devnum}:${distro_bootpart} ${prefix}${efi_fdtfile}; then run load_efi_dtb; fi;done;run boot_efi_bootmgr;if test -e ${devtype} ${devnum}:${distro_bootpart} efi/boot/bootaa64.efi; then echo Found EFI removable media binary efi/boot/bootaa64.efi; run boot_efi_binary; echo EFI LOAD FAILED: continuing...; fi; setenv efi_fdtfile
scan_dev_for_extlinux=if test -e ${devtype} ${devnum}:${distro_bootpart} ${prefix}${boot_syslinux_conf}; then echo Found ${prefix}${boot_syslinux_conf}; run boot_extlinux; echo SCRIPT FAILED: continuing...; fi
scan_dev_for_scripts=for script in ${boot_scripts}; do if test -e ${devtype} ${devnum}:${distro_bootpart} ${prefix}${script}; then echo Found U-Boot script ${prefix}${script}; run boot_a_script; echo SCRIPT FAILED: continuing...; fi; done
scan_sf_for_scripts=${devtype} read ${scriptaddr} ${script_offset_f} ${script_size_f}; source ${scriptaddr}; echo SCRIPT FAILED: continuing...
script_offset_f=0xffe000
script_size_f=0x2000
scriptaddr=0x00500000
sf_boot=if sf probe ${busnum}; then devtype=sf; run scan_sf_for_scripts; fi
soc=rk3399
stderr=serial,vidconsole
stdin=serial,usbkbd
stdout=serial,vidconsole
usb_boot=usb start; if usb dev ${devnum}; then devtype=usb; run scan_dev_for_boot_part; fi
vendor=firefly
EOF

cat > /usr/local/bin/switch-boot.sh <<'EOF'
#!/bin/bash
# ============================================================================
#  switch-boot.sh — 切换 Station P1 Pro 的启动设备（U-Boot 启动顺序）
# ============================================================================
#  用法：
#    sudo switch-boot.sh                 菜单选择（桌面图标也是这个）
#    sudo switch-boot.sh --status        看当前启动顺序
#    sudo switch-boot.sh --set nvme0     直接设置并从 M.2 启动
#    sudo switch-boot.sh --set mmc1      从 TF 卡启动
#    sudo switch-boot.sh --set mmc0      从 eMMC 启动
#    sudo switch-boot.sh --set default   恢复 TF -> M.2 -> eMMC
#      加 --no-reboot 只改不重启
# ============================================================================
set -u

ENV_TOOL="/usr/local/lib/switch-boot/uboot_env.py"
DEFAULT_TARGETS="mmc1 nvme0 mmc0 usb0 pxe dhcp sf0"

info() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
err()  { printf '\033[1;31m[错误]\033[0m %s\n' "$*" >&2; }

[ -x "$ENV_TOOL" ] || [ -f "$ENV_TOOL" ] || { err "找不到 $ENV_TOOL"; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
	if command -v sudo >/dev/null 2>&1; then
		exec sudo -E bash "$0" "$@"
	else
		err "需要 root 权限"
		exit 1
	fi
fi

get_targets() {
	python3 "$ENV_TOOL" get boot_targets 2>/dev/null || true
}

label_of() {
	case "$1" in
		nvme0) echo "M.2 NVMe" ;;
		mmc1)  echo "TF 卡" ;;
		mmc0)  echo "eMMC" ;;
		default|"") echo "默认顺序 (TF → M.2 → eMMC)" ;;
		*) echo "$1" ;;
	esac
}

apply() {
	local sel="$1" no_reboot="$2" targets label
	case "$sel" in
		1|nvme0)   targets="nvme0 mmc0 mmc1 usb0 pxe dhcp sf0"; label="M.2 NVMe" ;;
		2|mmc1)    targets="mmc1 nvme0 mmc0 usb0 pxe dhcp sf0";  label="TF 卡" ;;
		3|mmc0)    targets="mmc0 nvme0 mmc1 usb0 pxe dhcp sf0";  label="eMMC" ;;
		4|default) targets="$DEFAULT_TARGETS"; label="默认顺序 (TF → M.2 → eMMC)" ;;
		*) err "未知选项: $sel"; return 1 ;;
	esac

	python3 "$ENV_TOOL" set boot_targets "$targets" bootdelay 5 || {
		err "写入 U-Boot 环境失败"
		return 1
	}
	sync

	info "启动设备已设置为：$label"
	info "boot_targets = $targets   (bootdelay=5，方便按键进 U-Boot)"
	if [ "$no_reboot" = 1 ]; then
		info "已跳过重启（--no-reboot）"
		return 0
	fi
	echo
	echo "3 秒后自动重启…（Ctrl+C 取消）"
	for i in 3 2 1; do printf '  %s\r' "$i"; sleep 1; done
	echo
	reboot
}

ACTION=""
SETVAL=""
NO_REBOOT=0
while [ $# -gt 0 ]; do
	case "$1" in
		--status) ACTION=status ;;
		--set) shift; ACTION=set; SETVAL="${1:-}" ;;
		--no-reboot) NO_REBOOT=1 ;;
		-h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
		*) err "未知参数: $1（--help 查看用法）"; exit 2 ;;
	esac
	shift
done

case "$ACTION" in
	status)
		cur=$(get_targets)
		echo "当前 boot_targets: ${cur:-<无效/默认>}"
		echo "第一优先: $(echo "${cur:-$DEFAULT_TARGETS}" | awk '{print $1}') -> $(label_of "$(echo "${cur:-$DEFAULT_TARGETS}" | awk '{print $1}')")"
		exit 0
		;;
	set)
		apply "$SETVAL" "$NO_REBOOT"
		exit $?
		;;
esac

while true; do
	cur=$(get_targets)
	clear 2>/dev/null || true
	echo "==============================================="
	echo " Station P1 Pro 启动设备切换"
	echo "==============================================="
	echo " 当前 boot_targets: ${cur:-<无效，将用默认值重建>}"
	echo
	echo "   1) 从 M.2 NVMe 启动"
	echo "   2) 从 TF 卡启动"
	echo "   3) 从 eMMC 启动"
	echo "   4) 恢复默认顺序 (TF → M.2 → eMMC)"
	echo "   q) 退出"
	echo
	read -r -p "请选择 [1-4 / q] 后回车: " choice
	case "$choice" in
		1|2|3|4)
			apply "$choice" 0
			read -r -p "按回车返回菜单…" _
			;;
		q|Q) exit 0 ;;
		"") continue ;;
		*) warn "无效输入: $choice"; sleep 1 ;;
	esac
done
EOF
chmod 0755 /usr/local/bin/switch-boot.sh

cat > /usr/local/bin/cpu_perf.sh <<'EOF'
#!/bin/bash
# 把 RK3399 的 CPU 调频策略切到 performance（性能模式）。
# 只写 scaling_governor，不修改频率上下限，重启后恢复系统默认策略。
set -u

pause_if_tty() {
	[ -t 0 ] && read -r -p "执行完成，按回车关闭窗口..." _
	return 0
}

if [ "$(id -u)" -ne 0 ]; then
	echo "⚠️ 需要 root 权限执行，请用 sudo 或桌面图标运行"
	pause_if_tty
	exit 1
fi

ok=0
fail=0
for gov in /sys/devices/system/cpu/cpu[0-5]/cpufreq/scaling_governor; do
	[ -f "$gov" ] || continue
	if echo performance > "$gov" 2>/dev/null; then
		echo "✅ ${gov%/scaling_governor} -> performance"
		ok=$((ok + 1))
	else
		echo "❌ 无法写入 $gov"
		fail=$((fail + 1))
	fi
done

if [ "$ok" -eq 0 ]; then
	echo "❌ 没有找到可写的 cpufreq governor（内核可能未启用 cpufreq）"
	pause_if_tty
	exit 1
fi

echo
echo "当前策略："
for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
	[ -f "$gov" ] || continue
	printf '  cpu%-2s %s\n' \
		"$(echo "$gov" | sed -n 's|.*/cpu\([0-9]*\)/.*|\1|p')" \
		"$(cat "$gov")"
done

echo
echo "👉 查看命令：cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor"
[ "$fail" -eq 0 ] && echo "✅ 全部设置完成" || echo "⚠️ 有 $fail 个核心写入失败"
pause_if_tty
EOF
chmod 0755 /usr/local/bin/cpu_perf.sh

cat > /usr/local/share/applications/switch-boot.desktop <<'EOF'
[Desktop Entry]
Name=切换启动设备
Version=1.0
Exec=pkexec /usr/local/bin/switch-boot.sh
Comment=在 M.2 / TF 卡 / eMMC 之间切换启动设备
Icon=drive-harddisk
Type=Application
Terminal=true
StartupNotify=true
Categories=System;Utility;
EOF
chmod 0755 /usr/local/share/applications/switch-boot.desktop

cat > /usr/local/share/applications/cpu-perf.desktop <<'EOF'
[Desktop Entry]
Name=CPU 性能模式
Version=1.0
Exec=pkexec /usr/local/bin/cpu_perf.sh
Comment=把 RK3399 六个 CPU 核心的调频策略设为 performance
Icon=utilities-system-monitor
Type=Application
Terminal=true
StartupNotify=true
Categories=System;Utility;
EOF
chmod 0755 /usr/local/share/applications/cpu-perf.desktop

install -d -m 0755 /etc/polkit-1/rules.d
cat > /etc/polkit-1/rules.d/49-switch-boot.rules <<'EOF'
// 允许管理员组免密运行 switch-boot.sh（只匹配这个脚本）
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.policykit.exec" &&
        action.lookup("program") == "/usr/local/bin/switch-boot.sh" &&
        (subject.isInGroup("sudo") || subject.isInGroup("wheel"))) {
        return polkit.Result.YES;
    }
});
EOF
cat > /etc/polkit-1/rules.d/49-cpu-perf.rules <<'EOF'
// 允许管理员组免密运行 cpu_perf.sh（只匹配这个脚本）
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.policykit.exec" &&
        action.lookup("program") == "/usr/local/bin/cpu_perf.sh" &&
        (subject.isInGroup("sudo") || subject.isInGroup("wheel"))) {
        return polkit.Result.YES;
    }
});
EOF

while IFS= read -r home; do
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/Desktop"
	for pair in "switch-boot.desktop:切换启动设备.desktop" "cpu-perf.desktop:CPU 性能模式.desktop"; do
		src="/usr/local/share/applications/${pair%%:*}"
		dst="$home/Desktop/${pair#*:}"
		cp "$src" "$dst"
		chmod 0755 "$dst"
		chown "$u:$u" "$dst"
	done
	if command -v gio >/dev/null 2>&1; then
		su - "$u" -c "gio set '$home/Desktop/切换启动设备.desktop' metadata::trusted true" >/dev/null 2>&1 || true
		su - "$u" -c "gio set '$home/Desktop/CPU 性能模式.desktop' metadata::trusted true" >/dev/null 2>&1 || true
	fi
done < <(find /home -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
command -v update-desktop-database >/dev/null 2>&1 && \
	update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
info "启动切换 / CPU 性能工具安装完成"

# ------------------------------------------------------------------ 8. U-Boot（NVMe 启动）
info "写入带 NVMe 支持的 U-Boot 到 eMMC"
EMMC=""
for d in /sys/block/mmcblk[0-9]; do
	[ -e "$d" ] || continue
	if [ "$(cat "$d/device/type" 2>/dev/null)" = "MMC" ]; then
		EMMC="/dev/$(basename "$d")"
		break
	fi
done
[ -n "$EMMC" ] || die "找不到 eMMC（/sys/block/mmcblk*/device/type=MMC）"
info "eMMC: $EMMC"

if [ "$(dd if="$EMMC" bs=1 skip=$((64 * 512 + 0x800)) count=4 status=none)" != "RK33" ]; then
	warn "eMMC sector 64 未发现 RK33 idbloader（SPL 可能不存在，请确认能正常启动）"
fi

size=$(stat -c%s "$FIT")
sectors=$(((size + 511) / 512))
dd if="$FIT" of="$EMMC" bs=512 seek=$UBOOT_SECTOR conv=fsync status=none
sync
install -m 644 "$FIT" /boot/u-boot-nvme-ext.itb
info "U-Boot FIT 已写入 $EMMC sector $UBOOT_SECTOR（$sectors 扇区）"

if [ -b /dev/mtdblock0 ]; then
	if python3 /usr/local/lib/switch-boot/uboot_env.py set boot_targets "$BOOT_TARGETS" bootdelay 3 2>/dev/null; then
		info "U-Boot 环境: boot_targets=$BOOT_TARGETS, bootdelay=3"
	else
		warn "SPI U-Boot 环境写入失败；内置默认顺序仍是 TF→NVMe→eMMC"
	fi
else
	warn "没有 /dev/mtdblock0，跳过 SPI 环境写入（内置默认顺序已正确）"
fi

# ------------------------------------------------------------------ 9. 视频硬解
info "安装 VA-API 驱动（rkvdec/hantro 硬解）"
install -d -m 0755 "$(dirname "$VAAPI_DST")"
if [ -f "$VAAPI_DST" ] && [ "$(md5sum "$VAAPI_DST" | awk '{print $1}')" = "$(md5sum "$VAAPI_SO" | awk '{print $1}')" ]; then
	info "VA-API 驱动已是最新，跳过"
else
	install -m 0755 "$VAAPI_SO" "$VAAPI_DST"
	info "已安装 v4l2_request_drv_video.so"
fi

info "写入环境变量与 mpv/Chromium 配置"
grep -q '^LIBVA_DRIVER_NAME=' /etc/environment 2>/dev/null || \
	echo 'LIBVA_DRIVER_NAME=v4l2_request' >> /etc/environment
cat > /etc/profile.d/99-libva-v4l2-request.sh <<'EOF'
export LIBVA_DRIVER_NAME=v4l2_request
EOF
chmod 0644 /etc/profile.d/99-libva-v4l2-request.sh

install -d -m 0755 /etc/chromium.d
cat > /etc/chromium.d/99-station-p1-vaapi <<'EOF'
# Station P1 Pro / RK3399: VA-API hardware decode via libva-v4l2-request (rkvdec).
# The RK3399 render node is not on the PCI bus (--render-node-override required),
# and Bilibili must not see AV1 support or it serves AV1 (no hardware decoder):
# bili-noav1 overrides MediaSource.isTypeSupported for av01.
export LIBVA_DRIVER_NAME=v4l2_request
export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --render-node-override=/dev/dri/renderD128 --enable-features=AcceleratedVideoDecodeLinuxGL --disable-features=DisableLoadExtensionCommandLineSwitch --load-extension=/usr/local/share/bili-noav1"
EOF
chmod 0644 /etc/chromium.d/99-station-p1-vaapi

while IFS= read -r home; do
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/.config/environment.d" "$home/.config/mpv/scripts"
	printf 'LIBVA_DRIVER_NAME=v4l2_request\n' > "$home/.config/environment.d/90-libva.conf"
	touch "$home/.config/mpv/mpv.conf"
	for opt in \
		"hwdec=auto-safe" \
		"ytdl-format=bestvideo[vcodec^=hvc1]+bestaudio/bestvideo[vcodec^=avc1]+bestaudio/best" \
		"tone-mapping=clip" \
		"hdr-compute-peak=no" \
		"scale=bilinear" \
		"dscale=bilinear" \
		"correct-downscaling=no" \
		"linear-downscaling=no" \
		"deband=no" \
		"dither-depth=no"; do
		key=${opt%%=*}
		grep -q "^$key=" "$home/.config/mpv/mpv.conf" || echo "$opt" >> "$home/.config/mpv/mpv.conf"
	done
	cat > "$home/.config/mpv/scripts/volume-memory.lua" <<'EOF'
-- 记住上次音量：退出时保存，打开新文件时恢复
local state = mp.command_native({"expand-path", "~~/volume-memory"})
local function save()
    local v = mp.get_property_number("volume")
    if v then
        local f = io.open(state, "w")
        if f then f:write(string.format("%.1f", v)) f:close() end
    end
end
local function load()
    local f = io.open(state, "r")
    if f then
        local s = f:read("*a")
        f:close()
        local v = tonumber(s)
        if v then mp.set_property_number("volume", v) end
    end
end
mp.register_event("file-loaded", load)
mp.register_event("shutdown", save)
EOF
	chown -R "$u:$u" "$home/.config/environment.d" "$home/.config/mpv"
done < <(find /home -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
info "硬解配置完成（CMA=${CMA_MB}M 已写入 extlinux）"

# ------------------------------------------------------------------ 10. 锁定关键包
info "锁定内核 / U-Boot / BSP 包，防止 apt 升级覆盖"
mapfile -t PKGS < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null \
	| awk '$1 == "ii" || $1 == "hi" {print $2}' \
	| grep -E '^(linux-image|linux-dtb|linux-headers)-.*rockchip64$|^linux-u-boot-.*-current$|^armbian-bsp-cli-|^armbian-firmware$' || true)
for p in "${PKGS[@]:-}"; do
	[ -n "$p" ] || continue
	apt-mark hold "$p" >/dev/null 2>&1 && info "已锁定: $p"
done
for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; do
	systemctl disable --now "$u" >/dev/null 2>&1 || true
done
while IFS= read -r u; do
	[ -n "$u" ] || continue
	systemctl disable --now "$u" >/dev/null 2>&1 || true
done < <(systemctl list-unit-files --no-legend 2>/dev/null | awk '{print $1}' | grep -E '^armbian-updates' || true)

# ------------------------------------------------------------------ 11. 刷新桌面
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	uid=$(id -u "$u")
	pgrep -u "$uid" -x xfdesktop >/dev/null 2>&1 || continue
	su - "$u" -c "DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus xfdesktop --reload" >/dev/null 2>&1 || true
	su - "$u" -c "DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus xfce4-panel -r" >/dev/null 2>&1 || true
done

# ------------------------------------------------------------------ 12. 检查
echo
info "安装完成，检查结果："
echo "  DTB            : $(md5sum "$BOOT_DTB" | awk '{print $1}')  (默认频率版应为 be0b7a7b649530ae85e72c249b8c9482)"
grep -E '^[[:space:]]*(fdt|append)' "$CONF" | sed 's/^/  /'
echo "  U-Boot FIT     : $(md5sum /boot/u-boot-nvme-ext.itb | awk '{print $1}')"
echo "  WiFi 监管域    : $(cat /etc/default/wifi-regdom)"
if LIBVA_DRIVER_NAME=v4l2_request vainfo --display drm --device /dev/dri/renderD128 2>/dev/null \
	| grep -qE 'VAProfileH264High'; then
	echo "  VA-API         : 就绪（H.264/HEVC 等 profile 已上报）"
else
	warn "VA-API 自检未通过（重启后再用 vainfo 检查）"
fi
if gst-inspect-1.0 v4l2slh264dec >/dev/null 2>&1; then
	echo "  GStreamer      : v4l2codecs 就绪"
else
	warn "GStreamer v4l2codecs 未找到"
fi
echo "  服务           : $(systemctl is-enabled station-p1-audio station-p1-dp station-p1-layout station-p1-usb3-refresh wifi-regdom 2>/dev/null | tr '\n' ' ')"

echo
echo "全部安装完成。重启后生效（sudo reboot）。"
echo "重启后验证："
echo "  cat /sys/devices/system/cpu/cpu4/cpufreq/cpuinfo_max_freq   # 1800000（A72）"
echo "  cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq   # 1416000（A53）"
echo "  grep -o 'cma=[0-9]*M' /proc/cmdline                          # cma=280M"
echo "  cat /proc/device-tree/model                                  # Station P1 Pro"
echo
echo "如需恢复 apt 升级：sudo apt-mark unhold <上面列出的包名>"
