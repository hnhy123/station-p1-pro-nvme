#!/usr/bin/env bash
# ============================================================================
# 一键锁定.sh — Station P1 Pro 稳定补丁锁定
#
# 作用：防止 apt upgrade / 自动更新 覆盖这套已修好的功能
#   1. 锁住内核、DTB、U-Boot、Armbian BSP 等包（apt-mark hold）
#   2. 关闭自动更新（unattended-upgrades / apt-daily / armbian-updates）
#   3. 备份并校验关键文件（DTB、extlinux、DP/USB3/音频脚本与服务）
#   4. 安装 apt 钩子：每次 apt/dpkg 操作后自动校验并恢复被改动的关键文件
#
# 用法（在设备上以 root 运行）：
#   sudo bash 一键锁定.sh              # 锁定 + 备份（默认）
#   sudo bash 一键锁定.sh --status     # 查看锁定状态（只读）
#   sudo bash 一键锁定.sh --verify     # 校验并恢复关键文件
#   sudo bash 一键锁定.sh --unlock     # 解除锁定（恢复自动更新）
#   sudo bash 一键锁定.sh --repair-uboot  # 重新写入 U-Boot FIT 到 eMMC
#
# 建议：重烧固件并执行 install.sh 补丁后，运行一次本脚本。
# ============================================================================
set -euo pipefail

BD=/root/station-p1-lock
FILES_DIR=$BD/files
LOG=/var/log/station-p1-lock.log
FIT=/boot/u-boot-nvme-ext.itb
EMMC=/dev/mmcblk1
UBOOT_SECTOR=16384
HOOK=/etc/apt/apt.conf.d/99-station-p1-lock
SELF=/usr/local/sbin/station-p1-lock

MODE=${1:---lock}
QUIET=0
for a in "$@"; do [ "$a" = "--quiet" ] && QUIET=1; done

say() { [ "$QUIET" = 1 ] || echo "$*"; }
log() { echo "[$(date '+%F %T')] $*" >> "$LOG" 2>/dev/null || true; }

[ "$(id -u)" -eq 0 ] || { echo "需要 root，请用 sudo 运行"; exit 1; }
mkdir -p "$BD" "$(dirname "$LOG")"

# ---------------------------------------------------------------- 关键文件
CANDIDATES=(
	/boot/extlinux/extlinux.conf
	/boot/rk3399-roc-pc-plus-nvme.dtb
	/boot/dtb/rockchip/rk3399-roc-pc-plus-nvme.dtb
	/boot/u-boot-nvme-ext.itb
	/etc/modprobe.d/blacklist-typec-dp.conf
	/etc/udev/rules.d/99-station-p1-usb3-refresh.rules
	/etc/systemd/system/station-p1-dp.service
	/etc/systemd/system/station-p1-layout.service
	/etc/systemd/system/station-p1-usb3-refresh.service
	/etc/systemd/system/station-p1-audio.service
	/etc/systemd/system/wifi-regdom.service
	/etc/default/wifi-regdom
	/usr/local/bin/station-p1-dp-fix.sh
	/usr/local/bin/station-p1-dp-mode-guard.sh
	/usr/local/bin/station-p1-usb3-refresh.sh
	/usr/local/bin/station-p1-audio-fix.sh
	/usr/local/bin/station-p1-sink.py
	/usr/local/bin/audio-output.sh
)
for d in /home/*/.config/autostart/station-p1-sink.desktop; do
	[ -e "$d" ] && CANDIDATES+=("$d")
done

# ---------------------------------------------------------------- 包检测
detect_pkgs() {
	dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null \
		| awk '$1 == "ii" || $1 == "hi" {print $2}' \
		| grep -E '^(linux-image|linux-dtb|linux-headers)-.*rockchip64$|^linux-u-boot-.*-current$|^armbian-bsp-cli-|^armbian-firmware$' || true
}

# ---------------------------------------------------------------- 备份
do_backup() {
	rm -rf "$FILES_DIR"
	mkdir -p "$FILES_DIR"
	local n=0 missing=0
	for f in "${CANDIDATES[@]}"; do
		[ -e "$f" ] || { log "跳过缺失: $f"; missing=$((missing + 1)); continue; }
		cp -a --parents "$f" "$FILES_DIR/"
		n=$((n + 1))
	done
	(cd "$FILES_DIR" && find . -type f -print0 | xargs -0 md5sum) > "$BD/manifest.md5"
	uname -r > "$BD/kernel.release"
	readlink -f /boot/Image > "$BD/boot-image.target" 2>/dev/null || true
	if [ -f "$FIT" ]; then
		md5sum "$FIT" | awk '{print $1}' > "$BD/uboot-fit.md5"
		stat -c%s "$FIT" > "$BD/uboot-fit.size"
	fi
	log "备份 $n 个文件 -> $BD"
	say "已备份 $n 个关键文件到 $BD"
	if [ "$missing" -gt 0 ]; then
		say "注意: 有 $missing 个补丁文件不存在，请先运行 install.sh 再锁定"
	fi
}

# ---------------------------------------------------------------- 校验/恢复
# --check 只检查不恢复
do_verify() {
	local check_only=${1:-0}
	if [ ! -f "$BD/manifest.md5" ]; then
		say "还没有备份，请先运行一次: sudo bash 一键锁定.sh"
		return 1
	fi
	local changed=0
	while read -r sum rel; do
		[ -n "$sum" ] || continue
		local f="/${rel#./}"
		if [ -f "$f" ] && [ "$(md5sum "$f" | awk '{print $1}')" = "$sum" ]; then
			continue
		fi
		if [ "$check_only" = 1 ]; then
			say "  [异常] $f"
			changed=$((changed + 1))
			continue
		fi
		if [ -f "$FILES_DIR/$rel" ]; then
			mkdir -p "$(dirname "$f")"
			cp -a "$FILES_DIR/$rel" "$f"
			log "已恢复: $f"
			say "  [已恢复] $f"
			changed=$((changed + 1))
		fi
	done < "$BD/manifest.md5"

	local rec cur
	rec=$(cat "$BD/kernel.release" 2>/dev/null || true)
	cur=$(uname -r)
	if [ -n "$rec" ] && [ "$rec" != "$cur" ]; then
		say "  [警告] 运行内核 $cur ≠ 锁定时 $rec（内核被改过，建议重跑 install.sh 后重新锁定）"
		log "kernel changed: $rec -> $cur"
	fi

	if [ -f "$BD/uboot-fit.md5" ] && [ -b "$EMMC" ]; then
		local sz want got
		sz=$(cat "$BD/uboot-fit.size" 2>/dev/null || echo 0)
		want=$(cat "$BD/uboot-fit.md5" 2>/dev/null || true)
		if [ "$sz" -gt 0 ] && [ -n "$want" ]; then
			got=$(dd if="$EMMC" bs=512 skip=$UBOOT_SECTOR count=$(( (sz + 511) / 512 )) status=none \
				| head -c "$sz" | md5sum | awk '{print $1}')
			if [ "$got" != "$want" ]; then
				say "  [警告] eMMC U-Boot 区与备份不一致（可运行 --repair-uboot 重写）"
				log "uboot region mismatch"
			fi
		fi
	fi

	if [ "$changed" -eq 0 ]; then
		log "verify ok"
		say "关键文件全部正常"
	else
		log "verify: $changed 处已处理"
	fi
	return 0
}

# ---------------------------------------------------------------- 锁定
do_lock() {
	local pkgs
	mapfile -t pkgs < <(detect_pkgs)
	if [ "${#pkgs[@]}" -eq 0 ]; then
		say "未检测到内核/U-Boot/BSP 包"
	else
		for p in "${pkgs[@]}"; do
			apt-mark hold "$p" >/dev/null 2>&1 && say "已锁定包: $p"
		done
	fi
	apt-mark showhold > "$BD/holds.txt" 2>/dev/null || true

	for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; do
		if systemctl is-enabled "$u" >/dev/null 2>&1; then
			systemctl disable --now "$u" >/dev/null 2>&1 || true
			say "已停用自动更新: $u"
			log "disabled $u"
		fi
	done
	while read -r u; do
		[ -n "$u" ] || continue
		systemctl disable --now "$u" >/dev/null 2>&1 || true
		say "已停用 Armbian 自动更新: $u"
		log "disabled $u"
	done < <(systemctl list-unit-files --no-legend 2>/dev/null | awk '{print $1}' | grep -E '^armbian-updates' || true)

	if [ -f "$0" ]; then
		install -m 0755 "$0" "$SELF" 2>/dev/null || true
	fi
	cat > "$HOOK" <<EOF
// Station P1 Pro 补丁锁定：每次 apt/dpkg 操作后校验并恢复关键文件
DPkg::Post-Invoke { "$SELF --verify --quiet || true"; };
EOF
	say "已安装 apt 钩子: $HOOK"

	do_backup
	do_verify 0
}

# ---------------------------------------------------------------- 解锁
do_unlock() {
	while read -r p; do
		[ -n "$p" ] || continue
		apt-mark unhold "$p" >/dev/null 2>&1 && say "已解锁包: $p"
	done < <(apt-mark showhold 2>/dev/null || true)
	rm -f "$HOOK"
	say "已移除 apt 钩子"
	say "如需恢复自动更新: systemctl enable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer"
}

# ---------------------------------------------------------------- 重写 U-Boot
do_repair_uboot() {
	[ -f "$FIT" ] || { echo "缺少 $FIT"; exit 1; }
	[ -b "$EMMC" ] || { echo "找不到 $EMMC"; exit 1; }
	local sz sectors
	sz=$(stat -c%s "$FIT")
	sectors=$(( (sz + 511) / 512 ))
	say "写入 $FIT -> $EMMC sector $UBOOT_SECTOR ($sectors 扇区)"
	dd if="$FIT" of="$EMMC" bs=512 seek=$UBOOT_SECTOR conv=fsync status=none
	sync
	say "完成"
}

# ---------------------------------------------------------------- 状态
do_status() {
	echo "== 已锁定的包 =="
	apt-mark showhold 2>/dev/null || true
	echo
	echo "== 内核 =="
	echo "  运行: $(uname -r)"
	echo "  锁定: $(cat "$BD/kernel.release" 2>/dev/null || echo '未锁定')"
	echo
	echo "== 关键文件 =="
	do_verify 1
	echo
	echo "== 自动更新服务 =="
	for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; do
		local st
		st=$(systemctl is-enabled "$u" 2>/dev/null || true)
		[ -n "$st" ] || st="不存在"
		printf '  %-28s %s\n' "$u" "$st"
	done
}

case "$MODE" in
	--lock) do_lock ;;
	--verify) do_verify 0 ;;
	--status | --check) do_status ;;
	--unlock) do_unlock ;;
	--repair-uboot) do_repair_uboot ;;
	*)
		echo "用法: sudo bash $0 [--lock|--verify|--status|--unlock|--repair-uboot]"
		exit 1
		;;
esac
