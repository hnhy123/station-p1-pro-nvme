#!/usr/bin/env bash
# Station P1 Pro / ROC-RK3399-PC Pro — Armbian M.2 NVMe 启用与 NVMe 启动补丁
#
# 用法（在设备上以 root 运行）：
#   sudo ./install.sh              # 安装 DTB + NVMe U-Boot + 启动顺序
#   sudo ./install.sh --with-spl   # 额外写入 "eMMC 优先于 SPI" 的 SPL（可选）
#
# 适用于 Armbian station-p1（rk3399）extlinux 启动布局，eMMC 为 mmcblk1。
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
FILES="$HERE/files"
DTB_NAME=rk3399-roc-pc-plus-nvme.dtb
BOOT_DTB=/boot/$DTB_NAME
UBOOT_FIT="$FILES/u-boot-nvme-ext.itb"
SPL_BIN="$FILES/spl-emmc-first.bin"
EMMC=/dev/mmcblk1
UBOOT_SECTOR=16384                       # 8 MiB
SPL_SECTOR=64                            # 32 KiB
BOOT_TARGETS="mmc1 nvme0 mmc0 usb0 pxe dhcp sf0"
WITH_SPL=0
[ "${1:-}" = "--with-spl" ] && WITH_SPL=1

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "请用 root 运行"
[ -f "$FILES/$DTB_NAME" ] || die "缺少 $FILES/$DTB_NAME"
[ -f "$UBOOT_FIT" ] || die "缺少 $UBOOT_FIT"

model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || true)
case "$model" in
	*RK3399*) : ;;
	*) die "不是预期的板子（model=${model:-unknown}）" ;;
esac
info "board: $model"

# ---------------------------------------------------------------- 1. DTB
info "安装启用 PCIe(x2)+WiFi 的 DTB"
install -m 644 "$FILES/$DTB_NAME" "$BOOT_DTB"
mkdir -p /boot/dtb/rockchip
install -m 644 "$FILES/$DTB_NAME" "/boot/dtb/rockchip/$DTB_NAME"

# ---------------------------------------------------------------- 2. extlinux
CONF=/boot/extlinux/extlinux.conf
[ -f "$CONF" ] || die "找不到 $CONF（不是 Armbian extlinux 布局？）"
backup="$CONF.bak.$(date +%Y%m%d-%H%M%S)"
cp "$CONF" "$backup"
if grep -q '^[[:space:]]*fdt ' "$CONF"; then
	sed -i "s|^[[:space:]]*fdt .*|  fdt $BOOT_DTB|" "$CONF"
else
	sed -i "/^[[:space:]]*initrd /a\\  fdt $BOOT_DTB" "$CONF"
fi
info "extlinux.conf fdt -> $BOOT_DTB (备份: $backup)"

# ---------------------------------------------------------------- 2b. 音频 / 电源键
info "安装音频修复（3.5mm 耳机开关 + 默认输出选择）"
install -d -m 0755 /usr/local/bin
install -m 0755 "$HERE/audio-power/station-p1-audio-fix.sh" /usr/local/bin/
install -m 0755 "$HERE/audio-power/station-p1-sink.py" /usr/local/bin/
install -m 0755 "$HERE/audio-power/audio-output.sh" /usr/local/bin/
install -m 0644 "$HERE/audio-power/station-p1-audio.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now station-p1-audio.service || true

# 每个用户：登录后自动选 HDMI / USB-C DP / 模拟输出
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/.config/autostart"
	install -m 0644 -o "$u" -g "$u" "$HERE/audio-power/station-p1-sink.desktop" \
		"$home/.config/autostart/station-p1-sink.desktop"
done
info "音频修复完成（DTB 里已包含电源键 gpio-keys 节点）"

# ---------------------------------------------------------------- 2c. Type-C DP
info "安装 Type-C DP 支持（开机默认 1080p，HDMI 不受影响）"
install -m 0755 "$HERE/dp-altmode/station-p1-dp-fix.sh" /usr/local/bin/
install -m 0755 "$HERE/dp-altmode/station-p1-dp-mode-guard.sh" /usr/local/bin/
install -m 0755 "$HERE/dp-altmode/station-p1-usb3-refresh.sh" /usr/local/bin/
install -m 0644 "$HERE/dp-altmode/station-p1-layout.service" /etc/systemd/system/
install -m 0644 "$HERE/dp-altmode/station-p1-dp.service" /etc/systemd/system/
install -m 0644 "$HERE/dp-altmode/station-p1-usb3-refresh.service" /etc/systemd/system/
install -m 0644 "$HERE/dp-altmode/99-station-p1-usb3-refresh.rules" /etc/udev/rules.d/
# 开机内核阶段不加载 DP altmode（部分 USB-C→DP 适配器会让 cdn-dp 训练卡死）；
# 由 station-p1-dp.service 在 multi-user 阶段加载并重绑 fusb302 一次。
install -m 0644 "$HERE/dp-altmode/blacklist-typec-dp.conf" /etc/modprobe.d/
systemctl daemon-reload
udevadm control --reload-rules 2>/dev/null || true
systemctl enable station-p1-dp.service station-p1-layout.service \
	station-p1-usb3-refresh.service || true
# 清理早期的“桌面后判断一次 / 二选一”实验：当前策略是开机点亮 DP + 只固定 1080p
systemctl disable station-p1-display-boot.service 2>/dev/null || true
rm -f /etc/systemd/system/station-p1-display-boot.service \
      /usr/local/bin/station-p1-display-boot.sh \
      /usr/local/bin/station-p1-layout-single.sh \
      /usr/local/bin/station-p1-dp-mode.sh
systemctl daemon-reload

# DP 现在开机自动点亮，不再需要桌面的「启用 USB-C DP」手动工具，清理旧安装
rm -f /usr/local/bin/station-p1-dp-on.sh \
      /etc/polkit-1/rules.d/49-station-p1-dp.rules \
      "/usr/local/share/applications/启用USB-C DP.desktop"
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	rm -f "$home/.config/systemd/user/station-p1-dp-mode.service" \
	      "$home/.config/systemd/user/default.target.wants/station-p1-dp-mode.service" \
	      "$home/.config/autostart/station-p1-dp-mode.desktop" \
	      "$home/Desktop/启用USB-C DP.desktop" 2>/dev/null || true
done
info "显示策略：DP 开机 1920x1080，HDMI 保持原行为；DP 音频 card 'dp-sound' 随 DTB 启用"

# ---------------------------------------------------------------- 2d. B站播放
info "安装「播放B站」桌面图标（mpv + yt-dlp，HEVC 优先硬解 + no-AV1 扩展）"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq yt-dlp zenity >/dev/null 2>&1 || true
install -m 0755 "$HERE/bilibili/play-bilibili.sh" /usr/local/bin/
install -d -m 0755 /usr/local/share/applications
install -m 0644 "$HERE/bilibili/play-bilibili.desktop" /usr/local/share/applications/
install -d -m 0755 /usr/local/share/bili-noav1
install -m 0644 "$HERE/bilibili/noav1/manifest.json" "$HERE/bilibili/noav1/noav1.js" \
	/usr/local/share/bili-noav1/
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/Desktop"
	install -m 0755 -o "$u" -g "$u" "$HERE/bilibili/play-bilibili.desktop" \
		"$home/Desktop/播放B站.desktop"
done
info "「播放B站」已安装：桌面图标 / 应用菜单，双击粘贴链接即可"

# ---------------------------------------------------------------- 3. U-Boot
[ -b "$EMMC" ] || die "找不到 $EMMC（eMMC 启动设备）"

# 检查 SPL 是否存在（idbloader 的 RK33 在 sector 64 + 0x800）
if [ "$(dd if="$EMMC" bs=1 skip=$((SPL_SECTOR * 512 + 0x800)) count=4 status=none)" != "RK33" ]; then
	echo "WARNING: eMMC sector 64 未发现 RK33 idbloader，SPL 可能不存在"
fi

size=$(stat -c%s "$UBOOT_FIT")
sectors=$(( (size + 511) / 512 ))
bak="/root/uboot-backup-$(date +%Y%m%d-%H%M%S).bin"
info "备份当前 U-Boot 区域到 $bak"
dd if="$EMMC" of="$bak" bs=512 skip=$UBOOT_SECTOR count=$sectors status=none || true

info "写入带 NVMe 支持的 U-Boot 到 $EMMC（sector $UBOOT_SECTOR，$sectors 扇区）"
dd if="$UBOOT_FIT" of="$EMMC" bs=512 seek=$UBOOT_SECTOR conv=fsync status=none
sync
install -m 644 "$UBOOT_FIT" /boot/u-boot-nvme-ext.itb

# ---------------------------------------------------------------- 4. 可选 SPL
if [ "$WITH_SPL" = 1 ]; then
	[ -f "$SPL_BIN" ] || die "缺少 $SPL_BIN"
	info "写入 eMMC 优先的 SPL（sector $SPL_SECTOR）"
	dd if="$EMMC" of="/root/spl-backup-$(date +%Y%m%d-%H%M%S).bin" bs=512 skip=$SPL_SECTOR count=1024 status=none || true
	dd if="$SPL_BIN" of="$EMMC" bs=512 seek=$SPL_SECTOR conv=fsync status=none
	sync
fi

# ---------------------------------------------------------------- 5. U-Boot env
if command -v fw_setenv >/dev/null 2>&1; then
	[ -f /etc/fw_env.config ] || printf '/dev/mtd0 0x3F8000 0x8000 0x1000\n' > /etc/fw_env.config
	fw_setenv boot_targets "$BOOT_TARGETS" || echo "WARNING: fw_setenv 失败，请在 U-Boot 控制台手动设置"
	fw_setenv bootdelay 3 || true
	info "U-Boot 环境: boot_targets=$BOOT_TARGETS, bootdelay=3"
else
	# 没有 fw_setenv（Ubuntu 把 fw_printenv 拆到了 libubootenv-tool）。
	# 清空 SPI 里的 env，让 U-Boot 回落到编译内置的默认环境——
	# 本补丁的 U-Boot 默认顺序已经是 TF -> NVMe -> eMMC。
	if [ -b /dev/mtdblock0 ]; then
		info "未找到 fw_setenv，清空 SPI 环境区让 U-Boot 使用内置默认环境"
		dd if=/dev/zero of=/dev/mtdblock0 bs=4096 seek=1016 count=8 conv=fsync status=none
		sync
		info "已清空 SPI env (0x3F8000, 32KiB)"
	else
		echo "WARNING: 无法访问 SPI env，请在 U-Boot 控制台手动执行："
		echo "  setenv boot_targets \"$BOOT_TARGETS\"; saveenv"
	fi
fi

# ---------------------------------------------------------------- 6. UUID 冲突
root_src=$(findmnt -no SOURCE /)
cur_uuid=$(blkid -s UUID -o value "$root_src" || true)
if [ -n "${cur_uuid:-}" ]; then
	dup=$(lsblk -no UUID | grep -c "^$cur_uuid$" || true)
	if [ "$dup" -gt 1 ]; then
		info "检测到 root UUID $cur_uuid 在 $dup 个设备上重复，自动分配新 UUID"
		new_uuid=$(cat /proc/sys/kernel/random/uuid)
		tune2fs -U "$new_uuid" "$root_src"
		sed -i "s|$cur_uuid|$new_uuid|g" /etc/fstab
		sed -i "s|root=UUID=$cur_uuid|root=UUID=$new_uuid|" "$CONF"
		info "root UUID -> $new_uuid"
	fi
fi

# ---------------------------------------------------------------- 7. 检查
if [ -d /lib/firmware/brcm ]; then
	ls /lib/firmware/brcm/brcmfmac43456-sdio.bin >/dev/null 2>&1 || \
		ls /lib/firmware/brcm/brcmfmac4356-sdio.bin >/dev/null 2>&1 || \
		echo "WARNING: 未找到 AP6256/AP6356S WiFi 固件（brcmfmac43456/4356-sdio.bin）"
fi

# ---------------------------------------------------------------- 8. 可选：WiFi 监管域
# 5G 低信道（36-48）在国内监管域下是 DFS，brcmfmac 默认不扫描 DFS 信道，
# 于是“搜不到 5G”。WIFI_REGCOUNTRY=US 可以让这些信道参与扫描。
if [ -n "${WIFI_REGCOUNTRY:-}" ]; then
	if [ -f "$FILES/wifi-regdom.service" ]; then
		printf 'WIFI_REGDOM=%s\n' "$WIFI_REGCOUNTRY" > /etc/default/wifi-regdom
		install -m 644 "$FILES/wifi-regdom.service" /etc/systemd/system/wifi-regdom.service
		systemctl daemon-reload
		systemctl enable --now wifi-regdom.service || true
		info "WiFi 监管域 -> $WIFI_REGCOUNTRY（开机自动生效）"
	fi
fi

echo
echo "完成。重启后生效："
echo "  - M.2: PCIe 2.1 x2 (2.5GT/s), NVMe 可用"
echo "  - 启动顺序: TF 卡 -> M.2 -> eMMC"
echo "  - WiFi: wlan0 (AP6356S)"
echo
echo "回滚：用 $bak 覆盖回 eMMC sector $UBOOT_SECTOR，或从 ${backup} 恢复 extlinux.conf"
