#!/bin/bash
# ============================================================================
#  cpu_perf.sh — 把 RK3399 的 CPU 调频策略切到 performance（性能模式）
# ============================================================================
#  用法：
#    pkexec /usr/local/bin/cpu_perf.sh    桌面图标自动用这个
#    sudo cpu_perf.sh                     终端里手动运行
#
#  只写 scaling_governor，不修改频率上下限，重启后恢复系统默认策略。
# ============================================================================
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
