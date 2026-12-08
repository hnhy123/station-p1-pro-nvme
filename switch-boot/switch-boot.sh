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
#
#  原理：写 SPI flash 里的 U-Boot 环境变量 boot_targets/bootdelay。
#  当前环境无效（bad CRC）时会用内置默认值重建，不依赖 fw_setenv。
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
		1|nvme0)   targets="nvme0"; label="M.2 NVMe" ;;
		2|mmc1)    targets="mmc1";  label="TF 卡" ;;
		3|mmc0)    targets="mmc0";  label="eMMC" ;;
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

# ---------------------------- 命令行参数 ----------------------------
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

# ---------------------------- 交互菜单 ----------------------------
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
			# 走到这里说明没有重启（失败或取消）
			read -r -p "按回车返回菜单…" _
			;;
		q|Q) exit 0 ;;
		"") continue ;;
		*) warn "无效输入: $choice"; sleep 1 ;;
	esac
done
