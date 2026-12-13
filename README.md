# Station P1 Pro（ROC-RK3399-PC Pro）Armbian

面向 **Firefly ROC-RK3399-PC Pro / Station P1 Pro** 的 Armbian 补丁合集。
刷完固件后只需执行一个 `install.sh`，重启即可得到一套完整可用的系统：
M.2 NVMe 启动、Type-C DP、音频、WiFi 5G、蓝牙、视频硬解、B 站播放、超频。

仓库里有两个版本，除 CPU 频率外**内容完全相同**：

| 目录 | 大核 A72 | 小核 A53 | 说明 |
|---|---|---|---|
| `超频版/` | **2.0GHz @1.25V** | **1.5GHz @1.15V** |
| `不超频/` | 1.8GHz @1.20V | 1.416GHz @1.125V |

每个目录里都是：

```
install.sh          # 唯一入口，所有改动都在这一个脚本里
说明.txt            # 简短使用说明
files/              # 安装所需的二进制
  ├── rk3399-roc-pc-plus-nvme*.dtb    # 设备树（超频/默认频率）
  ├── rk3399-roc-pc-plus-nvme*.dts    # 对应源码
  ├── u-boot-nvme-ext.itb             # 带 NVMe 支持的自编译 U-Boot
  ├── v4l2_request_drv_video.so       # 预编译 VA-API 驱动（免联网编译）
  ├── spl-emmc-first.bin              # 恢复用（脚本不自动写）
  └── maskrom-loader-rk3399.bin       # Maskrom 恢复用（脚本不自动写）
```

## 快速开始

前提：已刷 Armbian `station-p1`（6.18 内核）固件，第一次开机完成，能联网。

```bash
cd 超频版            # 或 不超频
sudo ./install.sh
sudo reboot
```

WiFi 监管域默认 `US`，需要其它区域时：

```bash
WIFI_REGCOUNTRY=CN sudo ./install.sh
```

脚本面向全新系统，**不做任何备份/回滚**；重复执行是幂等的，只会重写同样的内容。

---

# 一、修复的 Bug

## 1. 启动与存储

### 1.1 M.2 NVMe 不识别 / 不稳定
- **现象**：插上 M.2 NVMe 无设备节点，或高负载下掉盘。
- **原因**：RK3399 该板型 PCIe x4 走线在主线上链路训练不稳定。
- **修复**：DTB 改用官方 x2 配置（`max-link-speed = <1>`，2.5GT/s），稳定识别。

### 1.2 无法从 NVMe 启动
- **现象**：系统只能从 eMMC / TF 启动。
- **原因**：原厂 U-Boot 不支持 NVMe，且启动顺序不含 `nvme0`。
- **修复**：自编译 U-Boot 2022.07，启用 NVMe、打启动顺序补丁，生成外部数据 FIT，
  写入 eMMC sector 16384；`boot_targets = mmc1 nvme0 mmc0 ...`（TF → NVMe → eMMC）。

### 1.3 克隆镜像后 root UUID 重复
- **现象**：eMMC / NVMe / TF 上存在相同 UUID，启动挂载错盘。
- **修复**：`install.sh` 检测重复 UUID，自动生成新 UUID，更新 `/etc/fstab` 与 extlinux。

### 1.4 SPI U-Boot 环境与内置启动顺序冲突
- **修复**：`uboot_env.py` 按 RK3399 SPI env 格式（CRC32 + 0x3F8000）写入
  `boot_targets` / `bootdelay`；环境损坏时用内置默认值重建。

## 2. Type-C DP / 显示

### 2.1 Type-C 插 DP 完全不亮
- **原因**：DT 缺 `typec-extcon` 桥，`cdn-dp` 没有接入 Type-C 的 connector graph；
  fusb302 内置，altmode 设备可能在 udev/驱动就绪前创建。
- **修复**：补 `typec-extcon` + `cdn-dp` 节点；`station-p1-dp.service` 在 multi-user
  阶段重绑 fusb302，让 displayport altmode 正常绑定。

### 2.2 部分 USB-C→DP 适配器开机卡死
- **原因**：内核启动阶段进入 DP altmode，`cdn-dp` 链路训练卡住。
- **修复**：内核阶段 `blacklist typec_displayport`，开机后再 `modprobe` 并重绑。

### 2.3 DP 3200x2000 断链
- **修复**：DP 连接时固定 `1920x1080`；HDMI 行为完全不变。

### 2.4 熄屏 / DPMS 后整机卡死
- **原因**：屏幕 blanked 时调用 xrandr 会让 X / cdn-dp 死锁；DPMS 关 DP 还会拆掉
  altmode，唤醒无法重新训练。
- **修复**：不用 DPMS 关 DP，改用 X 屏保；`dp-mode-guard` 稳态只读 sysfs，
  仅在 DP 状态变化时 `xset s reset` 后做一次 mode-set。

### 2.5 TCPM 停在 SRC_ATTACH_WAIT，DP 无反应
- **原因**：VBUS 被 PHY/regulator 抢管，TCPM 看不到 vSafe0V。
- **修复**：VBUS 归 TCPM；`u2phy0` otg-port 去掉 vbus `phy-supply`，
  相关 regulator 不再 always-on。

### 2.6 DP 拔掉后 USB3 设备掉到 USB2
- **原因**：Type-C USB3 lane 与 DP altmode 共用 tcphy0，DP 退出后 PHY 未复位。
- **修复**：extcon uevent 触发 `station-p1-usb3-refresh.service`，仅在 DP 1→0 时
  重绑 `fe800000.usb`（dwc3），下次插入恢复 5000M。

### 2.7 Type-C 口要当 USB3 host 用
- **修复**：dwc3 固定 `dr_mode = "host"`，保留 extcon 给 DP 使用；不做动态角色切换。

## 3. 音频 / 电源键

### 3.1 3.5mm 耳机无声
- **原因**：耳机插入检测 GPIO 在主线下不可靠，DAPM `Headphones` 开关保持关闭。
- **修复**：`station-p1-audio.service` 开机强制 `Headphones on` 并设置输出音量。

### 3.2 Type-C DP 没声音
- **原因**：缺 `dp-sound`（spdif + `cdn_dp` DAI 1）；i2s0 占用 PL330 DMA 线程。
- **修复**：DTB 启用 `dp-sound`，禁用 i2s0，DP 音频随 DP 输出。

### 3.3 默认输出不跟随 HDMI / DP
- **修复**：`station-p1-sink.py` 按 **HDMI → DP → 模拟** 选择默认 sink，登录时自动执行；
  热插拔后手动 `audio-output.sh auto`（udev 自动切换方案实测有副作用，已回滚）。

### 3.4 电源键无反应
- **修复**：DTB 增加 `gpio-keys` `KEY_POWER` 节点，交给 logind 弹关机对话框。

## 4. WiFi / 蓝牙

### 4.1 5GHz 低信道（36–48）搜不到
- **原因**：这些是 DFS 信道，默认监管域下 brcmfmac 不扫描。
- **修复**：`wifi-regdom.service` + `/etc/default/wifi-regdom`，默认 `US`，开机 `iw reg set`。

### 4.2 蓝牙打不开 / 没有 hci0
- **现象**：桌面蓝牙开关打不开，`hciconfig -a` 没有设备。
- **原因**：DTB 里 UART0 虽已启用，但缺少 AP6256 的 Bluetooth serdev 子节点，
  `hci_uart` 不会绑定，内核根本不会创建 `hci0`。
- **修复**：UART0 下补 `brcm,bcm43438-bt` 节点：
  BT_REG_ON=`GPIO0_B1`、BT_WAKE=`GPIO2_D2`、HOST_WAKE=`GPIO0_A4`、32k `lpo` 时钟；
  安装 `bluez`/`blueman`，开机 `bluetooth.service` 自动加载固件。

## 5. 视频硬解 / B 站

### 5.1 mpv / Chromium 不能硬解
- **原因**：rkvdec（H.264/HEVC/VP9）与 hantro（MPEG-2/VP8）只有内核 V4L2 stateless
  接口，缺用户态后端。
- **修复**：编译 `libva-v4l2-request`（thor2002ro 分支，commit `e912dc4`）作为 VA-API
  驱动；GStreamer 使用 `v4l2codecs`。驱动已预编译进 `files/`，安装时无需联网编译。

### 5.2 Chromium 仍然软解
- **原因**：RK3399 的 render node 不在 PCI 总线上，Chromium 找不到。
- **修复**：`--render-node-override=/dev/dri/renderD128` +
  `--enable-features=AcceleratedVideoDecodeLinuxGL`（写在 `/etc/chromium.d/`，apt 升级不覆盖）。

### 5.3 4K60 HDR 卡顿
- **原因**：CMA 128M 不够 4K；默认 HDR 色调映射太吃 GPU。
- **修复**：CMA 调到 **280M**；mpv 使用 `tone-mapping=clip`、`hdr-compute-peak=no`、
  bilinear 缩放等低开销选项。

### 5.4 B 站卡顿
- **原因**：B 站优先发 AV1，RK3399 没有 AV1 硬解，只能 dav1d 软解。
- **修复**：`bili-noav1` 扩展只把 AV1 报告为不支持，B 站改发 HEVC，Chromium 硬解。
  注意：**不能连 AVC 一起隐藏**，否则 B 站提示“不支持 HTML5”。

### 5.5 AVC level 5.1 仍被 Chromium 拒绝
- **说明**：`avc1.640033` 这类 profile/level 组合 Chromium VA-API 不接受；
  普通 level 4.1/5.1 的 H.264 正常硬解。选 HEVC 可绕开。

### 5.6 MPEG-2 High profile 无硬解
- **说明**：hantro 只支持 MPEG-2 Simple/Main，High profile 只能软解，属硬件限制。

### 5.7 Firefox 硬解
- **说明**：实测 Firefox 无法使用该 VA-API 驱动（libva 符号/库不匹配，从不打开
  `/dev/video*`），已放弃；浏览器硬解请用 Chromium。

## 6. 开机动画改跑码

### 6.1 开机只看到 plymouth 动画
- **修复**：extlinux `append` 去掉 `splash`、`plymouth.ignore-serial-consoles`，
  加 `plymouth.enable=0`，内核日志直接输出到串口/屏幕。

## 7. CPU 超频（仅超频版）

- 通过 DTB OPP 增加：
  - A72 `2.0GHz @ 1.25V`
  - A53 `1.5GHz @ 1.15V`
- 小核 1.6GHz 会报 `-EBUSY`（PLL 限制），最终定在 1.5GHz。
- 6 核 `stress-ng` 120 秒通过，峰值 83.3°C，无降频、无报错。
- 不超频版保留原厂 OPP（1.8GHz / 1.416GHz），其余功能完全一致。

---

# 二、改动清单

## 2.1 设备树（DTB/DTS）
- PCIe：x2 @ 2.5GT/s
- WiFi：SDIO（AP6256/AP6356S）
- 蓝牙：UART0 + `brcm,bcm43438-bt` serdev（BT_REG_ON / WAKE / HOST_WAKE / LPO）
- 电源键：`gpio-keys` `KEY_POWER`
- Type-C：`typec-extcon` 桥、`cdn-dp`、fusb302
- 音频：`dp-sound`（spdif + `cdn_dp` DAI 1）、es8388、禁用 i2s0
- USB：dwc3 `dr_mode = "host"`
- OPP：超频版额外 2.0GHz / 1.5GHz 两档

## 2.2 U-Boot / 启动
- U-Boot 2022.07 自编译：NVMe、启动顺序补丁、外部数据 FIT
- 写入 eMMC sector 16384；`/boot/u-boot-nvme-ext.itb` 留档
- `boot_targets = mmc1 nvme0 mmc0 usb0 pxe dhcp sf0`
- extlinux：`fdt` 指向自定义 DTB、`plymouth.enable=0`、`cma=280M`

## 2.3 系统脚本与服务

| 路径 | 作用 |
|---|---|
| `/usr/local/bin/station-p1-audio-fix.sh` | 强制 3.5mm Headphones 开关与音量 |
| `/usr/local/bin/station-p1-sink.py` | HDMI → DP → 模拟 默认输出选择 |
| `/usr/local/bin/audio-output.sh` | 手动切换输出（auto/hdmi/dp/analog/status） |
| `/usr/local/bin/station-p1-dp-fix.sh` | 开机重绑 fusb302，绑定 DP altmode |
| `/usr/local/bin/station-p1-dp-mode-guard.sh` | DP 固定 1080p，避免 xrandr 死锁 |
| `/usr/local/bin/station-p1-usb3-refresh.sh` | DP 退出后重绑 dwc3，恢复 USB3 5G |
| `/usr/local/bin/play-bilibili.sh` | mpv + yt-dlp 播放 B 站（HEVC 优先） |
| `/usr/local/bin/switch-boot.sh` | 切换启动盘（读写 SPI U-Boot env） |
| `/usr/local/bin/cpu_perf.sh` | 六核切 performance |
| `/usr/local/lib/switch-boot/uboot_env.py` | SPI U-Boot 环境读写 |
| `/usr/local/share/switch-boot/default-env.txt` | U-Boot 默认环境 |
| `/etc/systemd/system/station-p1-audio.service` | 音频修复 |
| `/etc/systemd/system/station-p1-dp.service` | 开机 DP altmode |
| `/etc/systemd/system/station-p1-layout.service` | DP 1080p guard |
| `/etc/systemd/system/station-p1-usb3-refresh.service` | DP 退出后 USB3 恢复 |
| `/etc/systemd/system/wifi-regdom.service` | WiFi 监管域 |
| `/etc/udev/rules.d/99-station-p1-usb3-refresh.rules` | extcon uevent 触发 USB3 恢复 |
| `/etc/modprobe.d/blacklist-typec-dp.conf` | 开机阶段不加载 typec_displayport |

## 2.4 配置 / 用户环境
- `/etc/environment`、`/etc/profile.d/99-libva-v4l2-request.sh`：
  `LIBVA_DRIVER_NAME=v4l2_request`
- `/etc/chromium.d/99-station-p1-vaapi`：render node、VA-API、no-AV1 扩展
- `/etc/default/wifi-regdom`：`WIFI_REGDOM=US`
- `~/.config/environment.d/90-libva.conf`
- `~/.config/mpv/mpv.conf`：`hwdec=auto-safe`、低成本 HDR、`ytdl-format`
- `~/.config/mpv/scripts/volume-memory.lua`：**mpv 音量记忆**
- `~/.config/autostart/station-p1-sink.desktop`：登录自动选默认输出
- `/usr/local/share/bili-noav1/`：no-AV1 扩展（`manifest.json` + `noav1.js`）
- apt 锁定：`linux-image-current-rockchip64`、`linux-dtb-current-rockchip64`、
  `linux-u-boot-station-p1-current`、`armbian-bsp-cli-station-p1-current`、`armbian-firmware`

## 2.5 桌面
- 「播放B站」：桌面图标 + 应用菜单
- 「切换启动设备」：桌面图标 + 应用菜单（polkit 免密）
- 「CPU 性能模式」：桌面图标 + 应用菜单（polkit 免密）

## 2.6 安装脚本
- 两个版本各自只有一个 `install.sh`
- 无备份、无回滚、无 apt 恢复钩子（全新烧录场景）
- 重复执行幂等

---

# 三、重启后验证

```bash
# CPU 频率
cat /sys/devices/system/cpu/cpu4/cpufreq/cpuinfo_max_freq   # 超频版 2000000，默认版 1800000
cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq   # 超频版 1500000，默认版 1416000

# CMA
grep -o 'cma=[0-9]*M' /proc/cmdline                          # cma=280M

# 硬解
vainfo --display drm --device /dev/dri/renderD128 | head
gst-inspect-1.0 v4l2slh264dec >/dev/null && echo OK

# 服务
systemctl is-enabled station-p1-audio station-p1-dp station-p1-layout \
                      station-p1-usb3-refresh wifi-regdom

# 启动盘
switch-boot.sh --status

# 默认音频输出
audio-output.sh status
```

# 四、已知限制（未修 / 修不了）

- **一线通（Type-C 同时供电+DP）屏幕偏暗**：PDO 电压/电流限制，属硬件行为；
  用 USB-A 口供电或显示器原装电源可满亮度。
- **AV1 无硬解**：RK3399 VPU 不支持，只能软解；已让 B 站改发 HEVC。
- **MPEG-2 High profile 无硬解**：hantro 只支持 Simple/Main。
- **Firefox 不能使用该 VA-API 驱动**：实测失败，浏览器硬解请用 Chromium。
- **B 站 `avc1.640033` 被 Chromium VA-API 拒绝**：选 HEVC 即可。
- **红外遥控未适配**：`gpio-ir-recv` 存在，但键位映射与 Firefly 遥控不匹配。

# 五、维护

需要 apt 升级时，先解锁对应包：

```bash
sudo apt-mark unhold linux-image-current-rockchip64 linux-dtb-current-rockchip64 \
                   linux-u-boot-station-p1-current \
                   armbian-bsp-cli-station-p1-current armbian-firmware
```

升级后如果启动配置被改动，重新执行对应版本的 `install.sh` 即可恢复。

重刷固件后同样只需：`sudo ./install.sh && sudo reboot`。
