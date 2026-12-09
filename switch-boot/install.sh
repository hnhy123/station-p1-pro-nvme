#!/bin/bash
# ============================================================================
#  install.sh — 安装「切换启动设备」+「CPU 性能模式」两个桌面工具
# ============================================================================
#  做的事：
#    1) switch-boot.sh          → /usr/local/bin/               (0755)
#    2) uboot_env.py            → /usr/local/lib/switch-boot/   (0755)
#    3) default-env.txt         → /usr/local/share/switch-boot/ (0644)
#    4) switch-boot.desktop     → /usr/local/share/applications/(0755)
#    5) 49-switch-boot.rules    → /etc/polkit-1/rules.d/        (0644)
#    6) cpu_perf.sh             → /usr/local/bin/               (0755)
#    7) cpu-perf.desktop        → /usr/local/share/applications/(0755)
#    8) 49-cpu-perf.rules       → /etc/polkit-1/rules.d/        (0644)
#    5)/8) 让桌面图标点开时不弹密码（只对这两个脚本免密）
#
#  用法：
#    sudo bash install.sh              在当前目录找源文件
#    sudo bash install.sh --no-polkit  不装 polkit 免密规则
#    sudo bash install.sh --uninstall  卸载
# ============================================================================
set -euo pipefail

BIN_DIR="/usr/local/bin"
LIB_DIR="/usr/local/lib/switch-boot"
SHARE_DIR="/usr/local/share/switch-boot"
APPS_DIR="/usr/local/share/applications"
POLKIT_DIR="/etc/polkit-1/rules.d"

UNINSTALL=0
POLKIT=1
SRC="$(cd "$(dirname "$0")" && pwd)"

info() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
err()  { printf '\033[1;31m[错误]\033[0m %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

while [ $# -gt 0 ]; do
	case "$1" in
		--uninstall) UNINSTALL=1 ;;
		--no-polkit) POLKIT=0 ;;
		-h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
		*) die "未知参数: $1（--help 查看用法）" ;;
	esac
	shift
done

if [ "$(id -u)" -ne 0 ]; then
	if command -v sudo >/dev/null 2>&1; then
		info "需要 root 权限，正在用 sudo 重新执行…"
		exec sudo -E bash "$0" "$@"
	else
		die "需要 root 权限"
	fi
fi

if [ "$UNINSTALL" = 1 ]; then
	rm -f "$BIN_DIR/switch-boot.sh"
	rm -f "$LIB_DIR/uboot_env.py"; rmdir "$LIB_DIR" 2>/dev/null || true
	rm -rf "$SHARE_DIR"
	rm -f "$APPS_DIR/switch-boot.desktop" "$APPS_DIR/cpu-perf.desktop"
	rm -f "$POLKIT_DIR/49-switch-boot.rules" "$POLKIT_DIR/49-cpu-perf.rules"
	rm -f "$BIN_DIR/cpu_perf.sh"
	for home in /home/*; do
		rm -f "$home/Desktop/切换启动设备.desktop" \
		      "$home/Desktop/CPU 性能模式.desktop" 2>/dev/null || true
	done
	info "已卸载（SPI 里的 boot_targets 配置保留，CPU 调频策略不受影响）"
	exit 0
fi

for f in switch-boot.sh uboot_env.py default-env.txt switch-boot.desktop \
	 cpu_perf.sh cpu-perf.desktop 49-cpu-perf.rules; do
	[ -f "$SRC/$f" ] || die "缺少源文件 $SRC/$f"
done

info "安装程序文件"
install -d -m 0755 "$LIB_DIR" "$SHARE_DIR" "$APPS_DIR"
install -m 0755 "$SRC/switch-boot.sh" "$BIN_DIR/switch-boot.sh"
install -m 0755 "$SRC/uboot_env.py" "$LIB_DIR/uboot_env.py"
install -m 0644 "$SRC/default-env.txt" "$SHARE_DIR/default-env.txt"
install -m 0755 "$SRC/switch-boot.desktop" "$APPS_DIR/switch-boot.desktop"
install -m 0755 "$SRC/cpu_perf.sh" "$BIN_DIR/cpu_perf.sh"
install -m 0755 "$SRC/cpu-perf.desktop" "$APPS_DIR/cpu-perf.desktop"

if [ "$POLKIT" = 1 ] && [ -d "$POLKIT_DIR" ]; then
	info "安装 polkit 免密规则（仅对 switch-boot.sh / cpu_perf.sh）"
	install -m 0644 "$SRC/49-switch-boot.rules" "$POLKIT_DIR/49-switch-boot.rules"
	install -m 0644 "$SRC/49-cpu-perf.rules" "$POLKIT_DIR/49-cpu-perf.rules"
fi

# 桌面图标：给每个有 ~/Desktop 的用户放启动器
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	desk="$home/Desktop"
	[ -d "$desk" ] || continue
	install -m 0755 -o "$u" -g "$u" "$SRC/switch-boot.desktop" "$desk/切换启动设备.desktop"
	install -m 0755 -o "$u" -g "$u" "$SRC/cpu-perf.desktop" "$desk/CPU 性能模式.desktop"
	# GNOME 需要 trusted 元数据；XFCE/老 gvfs 不支持，忽略即可
	if command -v gio >/dev/null 2>&1; then
		for n in "切换启动设备.desktop" "CPU 性能模式.desktop"; do
			su - "$u" -c "gio set '$desk/$n' metadata::trusted true" >/dev/null 2>&1 || true
		done
	fi
	info "已添加桌面图标: $desk/切换启动设备.desktop、CPU 性能模式.desktop"
done

# 刷新菜单和 XFCE 桌面/面板
command -v update-desktop-database >/dev/null 2>&1 && \
	update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
sleep 1
for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home"); id "$u" >/dev/null 2>&1 || continue
	uid=$(id -u "$u")
	pgrep -u "$uid" -x xfdesktop >/dev/null 2>&1 || continue
	su - "$u" -c "DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus xfdesktop --reload" >/dev/null 2>&1 || true
	su - "$u" -c "DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus xfce4-panel -r" >/dev/null 2>&1 || true
done

echo
info "安装完成"
echo "  桌面：应用菜单里的「切换启动设备」「CPU 性能模式」"
echo "  启动盘：sudo switch-boot.sh        查看：switch-boot.sh --status"
echo "  直接指定：sudo switch-boot.sh --set nvme0|mmc1|mmc0|default"
echo "  性能模式：sudo cpu_perf.sh（点桌面图标免密）"
