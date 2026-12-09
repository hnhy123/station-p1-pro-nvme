# 手动切换启动盘 + CPU 性能模式（Station P1 Pro）

同一个 `install.sh` 安装两个桌面小工具：

1. **切换启动设备**：在 M.2 / TF 卡 / eMMC 之间切换启动设备。写入的是 SPI flash
   里的 U-Boot 环境变量 `boot_targets`，**持久生效**，直到你再次切换。
2. **CPU 性能模式**：把 RK3399 六个核心的调频策略切到 `performance`。
   只写 `scaling_governor`，不改频率上下限，重启后恢复系统默认策略。

## 安装

```bash
# 把本目录整个拷到设备，例如 /root/switch-boot
sudo bash install.sh
```

装好后：

- 桌面出现「切换启动设备」「CPU 性能模式」两个图标（XFCE/GNOME）
- 应用菜单里也有这两个工具
- 终端命令：`sudo switch-boot.sh`、`sudo cpu_perf.sh`
- 桌面图标通过 polkit 免密运行（只对这两个脚本）

## 使用

```bash
sudo switch-boot.sh                # 菜单：1 M.2 / 2 TF / 3 eMMC / 4 恢复默认 / q 退出
switch-boot.sh --status            # 查看当前启动顺序
sudo switch-boot.sh --set nvme0    # 从 M.2 启动（持久）
sudo switch-boot.sh --set mmc1     # 从 TF 卡启动
sudo switch-boot.sh --set mmc0     # 从 eMMC 启动
sudo switch-boot.sh --set default  # 恢复 TF -> M.2 -> eMMC
# 任意 --set 后加 --no-reboot 只改不重启

sudo cpu_perf.sh                   # 设置 performance，并列出当前各核策略
cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor   # 手动查看
```

切换启动盘选定后 3 秒自动重启。

## 说明

- 仅本次临时切换（不改配置）请用 U-Boot 控制台：`run bootcmd_nvme0` / `run bootcmd_mmc0`
- SPI 里的 env 如果是坏的（bad CRC），本工具会用 `default-env.txt` 自动重建，不依赖 `fw_setenv`
- 想从 eMMC 系统切回 M.2，eMMC 系统里也要装一份本工具
- CPU 性能模式是运行时设置，重启后不保留；需要开机自动生效可自行加 systemd 服务

## 文件

| 文件 | 说明 |
|---|---|
| `switch-boot.sh` | 启动盘主程序（菜单 + `--set/--status`） |
| `uboot_env.py` | 读写 SPI 里的 U-Boot env（CRC 校验/重建） |
| `default-env.txt` | U-Boot 默认环境（env 损坏时重建用） |
| `switch-boot.desktop` | 「切换启动设备」桌面/菜单启动器 |
| `cpu_perf.sh` | CPU 调频策略 → performance |
| `cpu-perf.desktop` | 「CPU 性能模式」桌面/菜单启动器 |
| `49-switch-boot.rules` | polkit 免密规则（只对 `switch-boot.sh`） |
| `49-cpu-perf.rules` | polkit 免密规则（只对 `cpu_perf.sh`） |
| `install.sh` | 安装/卸载脚本（两个工具一起装） |
