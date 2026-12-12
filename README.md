# Station P1 Pro (ROC-RK3399-PC Pro) — Armbian 功能补丁合集

让 Armbian（`station-p1`，RK3399）在 Firefly ROC-RK3399-PC Pro / Station P1 Pro 上：

- **识别 M.2 NVMe 固态**（PCIe 2.1 **x2** @ 2.5GT/s，按官方规格）
- **从 M.2 启动**，启动顺序 **TF 卡 → M.2 → eMMC**
- **启用板载 WiFi**（AP6356S / BCM43456，SDIO）
- **HDMI / USB-C DP / 3.5mm 音频**，物理电源键
- **USB-C DisplayPort alt mode**（开机 1080p，HDMI 不受影响）
- **视频硬解**：rkvdec / hantro + VA-API（`libva-v4l2-request`），mpv / Chromium / GStreamer
- **B 站播放**：no-AV1 扩展 + mpv/yt-dlp，HEVC 优先、AVC 兜底
- 附带可选小工具：**切换启动盘**、**CPU 性能模式**、**一键硬解**、**一键锁定**

测试环境：Armbian community 26.11.0-trunk.137，内核 6.18.64-current-rockchip64，U-Boot 2022.07。

---

## 1. 根因

| 问题 | 原因 |
|---|---|
| M.2 不识别 | 主线 `rk3399-roc-pc-plus.dts` 完全没有 PCIe 节点，SoC dtsi 里 `pcie0` 默认 `disabled` |
| 不能从 M.2 启动 | Armbian 的 U-Boot 只编了 `nvme-blk`，**缺少 `nvme-pci`**；且默认 `boot_targets` 里 eMMC 在 NVMe 之前 |
| WiFi 不工作 | 主线 DTB 里 `sdio0` 是 `disabled`，SDIO 总线不建，AP6356S 不枚举 |

关于链路宽度：Firefly 官方规格为 **PCIe 2.1 x2**；实测把 `num-lanes` 设为 4 时链路也能训练到 x4，但按“稳定优先”采用官方 x2。
速率固定 **2.5GT/s（Gen1）**：RK3399 datasheet 上限就是 2.5GT/s，主线也有 commit 禁止尝试 5GT/s。

---

## 2. 一键安装

把整个目录拷到设备（例如 `/root/station-p1-pro-nvme`），然后：

```bash
sudo ./install.sh
```

脚本会做：

1. 安装 `rk3399-roc-pc-plus-nvme.dtb` 到 `/boot/`（稳定路径）和 `/boot/dtb/rockchip/`；
2. 修改 `/boot/extlinux/extlinux.conf` 的 `fdt` 指向该 DTB；
3. 备份并写入带 NVMe 支持的 U-Boot 到 eMMC（sector 16384 / 8MiB）；
4. 通过 `fw_setenv` 设置 `boot_targets="mmc1 nvme0 mmc0 usb0 pxe dhcp sf0"`、`bootdelay=3`；
5. 如果发现两块盘 root UUID 相同（同一镜像克隆），自动给当前系统分配新 UUID 并更新 fstab/extlinux；
6. 安装音频修复（耳机 DAPM 开关 + 默认输出选择）和 USB-C DP 服务（开机 1080p）。

CPU 性能模式和切换启动盘是 `switch-boot/` 里的独立小工具，见第 11、12 节。

可选：

```bash
sudo ./install.sh --with-spl
```

额外把 SPL（U-Boot 第一阶段）写成 **eMMC 优先于 SPI**。只有在 SPI flash 里残留了可启动的旧 U-Boot（会抢占启动）时才需要；一般不用。

完成后重启。

### 一个脚本修哪些问题？

| 问题 | install.sh 是否修复 |
|---|---|
| M.2 / NVMe 不识别 | ✅ 装启用 PCIe 的 DTB |
| 不能从 M.2 启动 / 启动顺序 | ✅ 写 NVMe U-Boot + 设置 TF→NVMe→eMMC |
| WiFi 不工作（无 wlan0） | ✅ DTB 启用 sdio0 + vcc_wifi |
| 5G WiFi 搜不到（ch36-48） | ⚠️ 需要参数：`WIFI_REGCOUNTRY=US sudo -E ./install.sh`（或把路由器 5G 改到 149-165 后保持 CN） |
| 3.5mm 耳机没声音 | ✅ 耳机 DAPM 开关服务 |
| HDMI / USB-C DP 没声音 | ✅ DTB 声卡 + 默认输出自动选择 |
| 物理电源键无效 | ✅ DTB gpio-keys |
| USB-C DP 不显示 | ✅ DTB + 开机 DP 服务（固定 1080p） |

> **只给当前运行的系统盘打补丁。**
> 如果 eMMC 和 M.2 都刷了 Armbian，请分别在两个系统里各跑一次 `install.sh`。
> 只修一个盘时要注意：启动顺序是 TF→NVMe→eMMC，一旦 M.2 上有未打补丁的系统，
> U-Boot 会优先从 M.2 启动，而它的 DTB 仍禁用 PCIe，内核会找不到 NVMe root。

---

## 3. 手动安装

```bash
# 1) DTB
install -m644 files/rk3399-roc-pc-plus-nvme.dtb /boot/rk3399-roc-pc-plus-nvme.dtb
install -m644 files/rk3399-roc-pc-plus-nvme.dtb /boot/dtb/rockchip/
sed -i 's|^  fdt .*|  fdt /boot/rk3399-roc-pc-plus-nvme.dtb|' /boot/extlinux/extlinux.conf

# 2) NVMe U-Boot 到 eMMC（8MiB 处）
dd if=files/u-boot-nvme-ext.itb of=/dev/mmcblk1 bs=512 seek=16384 conv=fsync

# 3) U-Boot 环境（SPI NOR 0x3F8000）
printf '/dev/mtd0 0x3F8000 0x8000 0x1000\n' > /etc/fw_env.config
fw_setenv boot_targets "mmc1 nvme0 mmc0 usb0 pxe dhcp sf0"
fw_setenv bootdelay 3
```

---

## 4. U-Boot 源码与编译

**方式一（推荐，一条命令）**：源码包已经打好补丁，直接用脚本编译并重打包 FIT：

```bash
cd files
./build-uboot.sh          # 产物: files/u-boot-nvme-ext-new.itb
```

脚本会解压 `uboot-2022.07-station-p1-src.tar.xz`、编译 `u-boot-nodtb.bin`，
再从现有 `u-boot-nvme-ext.itb` 里提取 BL31 段和 `u-boot.dtb`，用 `mkimage -E` 重新打包。
依赖：`gcc-aarch64-linux-gnu`、`make`、`bison`、`flex`、`dtc`、`u-boot-tools`。

**方式二（从上游源码手动来）**：补丁与配置片段在 `files/`：

- `uboot-0001-rk3399-station-p1-boot-order.patch`：把 RK3399 默认启动顺序改成 TF → NVMe → eMMC
- `uboot-nvme.config`：需要打开的配置
- `uboot-2022.07-station-p1-src.tar.xz`：U-Boot 2022.07 完整源码（已应用上述补丁，无 .git）

```bash
git clone --depth 1 --branch v2022.07 https://github.com/u-boot/u-boot.git
cd u-boot
patch -p1 < .../uboot-0001-rk3399-station-p1-boot-order.patch
make roc-pc-rk3399_defconfig
cat .../uboot-nvme.config >> .config
make olddefconfig
make CROSS_COMPILE=aarch64-linux-gnu- u-boot-nodtb.bin -j8
```

然后用原厂 FIT 里的 BL31 段 + `files/uboot-nvme.its` 重新打包（**必须带 `-E` 使用外部数据**，
否则 SPL 会报 `Could not get FIT buffer ... check CONFIG_SYS_SPL_MALLOC_SIZE`）：

```bash
mkimage -E -f uboot-nvme.its u-boot-nvme-ext.itb
```

---

## 5. 实测结果

PCIe（内核）：

```
LnkCap: Speed 2.5GT/s, Width x2
LnkSta: Speed 2.5GT/s, Width x2
01:00.0 Non-Volatile memory controller: Kingston KC3000/FURY Renegade (2646:5013)
```

启动：

```
Scanning nvme 0:1...
Found /boot/extlinux/extlinux.conf
Retrieving file: /boot/uInitrd
Retrieving file: /boot/Image
Retrieving file: /boot/rk3399-roc-pc-plus-nvme.dtb
EXT4-fs (nvme0n1p1): mounted filesystem ... r/w
```

顺序读写（O_DIRECT，dd）：

| 项目 | 速度 |
|---|---|
| 顺序读 2GiB (bs=1M) | ~347 MB/s |
| 顺序读 2GiB (bs=4M) | ~415 MB/s |
| 顺序写 1GiB (bs=1M) | ~302 MB/s |
| 回读 1GiB | ~351 MB/s |
| 4 路并发读（各 512MiB） | 合计 ~460 MB/s |

PCIe 2.1 x2 理论带宽 **500 MB/s**，4 路并发合计 460 MB/s ≈ 92%，链路已经跑满；
单线程 347 MB/s 主要是 RK3399 上 dd/CPU 的限制。想要更高只能上 x4（理论上限 1 GB/s），
但官方规格是 x2，本补丁按官方配置。

WiFi：

```
mmc2: new UHS-I speed SDR104 SDIO card at address 0001
brcmfmac: Firmware: BCM4345/9 wl0: ...
wlan0
```

### 5G WiFi 搜不到（DFS 信道）

如果 5G AP 在 **ch36–48（5150–5250MHz）**，而监管域是 `CN`，cfg80211 会把这些信道标为
**DFS**，brcmfmac 固件默认不扫描 DFS 信道，所以扫描列表里只有 2.4G 和 ch149+ 的 5G。

两种解法：

1. 路由器 5G 信道改到 **149–165**（CN 下非 DFS）；
2. 或让板子使用 US 监管域（5170–5250 非 DFS）：

```bash
WIFI_REGCOUNTRY=US sudo -E ./install.sh   # 安装并开机自动生效
# 或者手动：
iw reg set US
```

（`WIFI_REGCOUNTRY` 安装的是 `/etc/systemd/system/wifi-regdom.service`，
可通过 `/etc/default/wifi-regdom` 修改。）

---

## 6. SPI Flash

板载 SPI NOR 为 **Winbond w25q128，16 MiB**（Linux 下 `/dev/mtd0`，U-Boot 识别为 `w25q128`）：

- U-Boot 环境保存在 SPI `0x3F8000`（32KiB 大小），`/etc/fw_env.config` 即指向这里；
- 本补丁不把 U-Boot 放在 SPI，NVMe U-Boot 写在 eMMC；
- 如果 SPI 里曾经写过 FIT，可在 U-Boot 控制台执行 `sf probe; sf erase 0x60000 0x200000` 清掉。

---

## 7. Maskrom 恢复

板子起不来时：

1. 断电 → 按住板上 RECOVERY → 插 USB-C 到电脑/上电 → 松开；
2. 电脑上（已装 rkdeveloptool）：

```bash
R=rkdeveloptool
$R ld
$R db files/maskrom-loader-rk3399.bin
$R wl 16384 /path/to/armbian-u-boot.itb   # 恢复原版 U-Boot
$R rd
```

`files/maskrom-loader-rk3399.bin` 是从 Firefly 官方 Android10 固件（RKFW）里解出的 RK3399 miniloader。

---

## 8. 文件清单

| 文件 | 说明 |
|---|---|
| `install.sh` | 一键安装脚本 |
| `一键硬解.sh` | 视频硬解一键安装（VA-API 驱动 + CMA + mpv/Chromium 配置） |
| `一键锁定.sh` | 补丁锁定（apt hold + 每次 apt 后自动校验/恢复） |
| `bilibili/play-bilibili.sh` | B 站播放：mpv + yt-dlp（HEVC 优先硬解） |
| `bilibili/play-bilibili.desktop` | 「播放B站」桌面/菜单图标 |
| `bilibili/noav1/` | Chromium no-AV1 扩展（对 B 站隐藏 AV1，让 B 站改推 HEVC） |
| `files/rk3399-roc-pc-plus-nvme.dtb` | 启用 PCIe(x2)+WiFi 的 DTB |
| `files/rk3399-roc-pc-plus-nvme.dts` | 对应完整反编译 DTS |
| `files/rk3399-roc-pc-plus-pcie-wifi.dtsi` | 可直接 include 的 dtsi（推荐上游用） |
| `files/u-boot-nvme-ext.itb` | 带 NVMe 支持的 U-Boot FIT（外部数据） |
| `files/uboot-nvme.its` | FIT 打包描述 |
| `files/uboot-nvme.config` | U-Boot 配置片段 |
| `files/uboot-0001-rk3399-station-p1-boot-order.patch` | 默认启动顺序补丁 |
| `files/spl-emmc-first.bin` | 可选：eMMC 优先的 SPL |
| `files/maskrom-loader-rk3399.bin` | Maskrom 恢复用 loader |
| `files/uboot-2022.07-station-p1-src.tar.xz` | U-Boot 2022.07 完整源码（已打补丁，15MB） |
| `files/build-uboot.sh` | 一键编译源码并重打包 FIT 的脚本 |
| `files/wifi-regdom.service` | 可选：开机设置 WiFi 监管域（解决 5G DFS 信道扫不到） |

---

## 9. Type-C DisplayPort（DP 1.2 alt mode + DP 音频）

主线 rk3399 DTB 里 `dp@fec00000` 默认 disabled，且 RK3399 的 Type-C DP 需要
`typec-extcon` 桥接（Armbian 内核已带 `typec-extcon.ko` / `typec_displayport.ko`）。

新 DTB 补了：`typec-extcon` 桥、`cdn-dp` enable + extcon + `tcphy0_dp`、fusb0
connector（PDO / mode-switch / orientation-switch / altmode / 3 个 port graph）、
`tcphy0`/`u2phy0`/`dwc3` 的 extcon 和 `dr_mode=otg`。

**显示**：DP 开机默认 1920×1080（显示器首选的 3200×2000@60 会让 RK3399 这条
DP 链路训练失败/花屏），HDMI 完全不受影响、保持原行为。`typec_displayport`
开机阶段不加载（blacklist），`station-p1-dp.service` 在 multi-user 阶段加载并
在需要时重绑 fusb302（`7-0022`）一次；`station-p1-layout.service` 里的
`station-p1-dp-mode-guard.sh` 只做一件事：DP 接上后把 DP-1 设成 1920×1080，
不碰 HDMI、不改布局。桌面图标 **「启用 USB-C DP」** 可手动强制点亮。
如果 DP 点亮过程中整机卡死：断电（12V）重启，系统本身不受影响。

> **电源管理 / 熄屏 / 拔插（重要，2026-12-10 根因修复）**
>
> 1. **VBUS 必须由 TCPM 独占控制**。原 vendor DTB 有两个问题：
>    - `vcc_vbus_typec1` 带 `regulator-always-on`
>    - `u2phy0` 的 `otg-port` 把 `vcc_vbus_typec1` 当 `phy-supply`
>
>    只要其中一个在，Type-C 5V 就会在 TCPM 协商前被拉高，TCPM 永远等不到
>    vSafe0V，状态机停在 `SRC_ATTACH_WAIT`：没有 partner、没有 DP，拔插也救不回。
>    DTB 已去掉这两处（`regulator-always-on` 和 otg-port 的 `phy-supply`），
>    现在 VBUS 由 fusb302/TCPM 在 attach 时打开、detach 时关闭，拔插稳定。
>
> 2. **稳态下不能反复调 xrandr**。设模式的 X 请求会让屏幕退出黑屏（黑了 4 秒
>    又亮）；更严重的是在屏保黑屏/DPMS-off 状态下调用 xrandr 会让 X/cdn-dp
>    死锁、整机卡死。`station-p1-dp-mode-guard.sh` 现在只在 sysfs 状态
>    （`status/dpms/enabled`）变化时动作一次：先 `xset s reset` 解除屏保，
>    再设 1920×1080；平时只读 sysfs，不碰 X。
>
> 3. 熄屏用 **X screen saver 软件黑屏**（600 秒），并常驻 `xset -dpms`；
>    画面全黑但 DP 链路保持，键盘/鼠标一动立即恢复。代价是显示器背光不关。
>
> 已验证：开机（线插着或后插）、拔插重连、15 秒熄屏→键盘唤醒、DP 音频均正常。

**DP 音频**：DTB 里新增 `dp-sound`（simple-audio-card：cpu = `&spdif`，
codec = `<&dp 1>` 的 spdif-hifi），并启用 `spdif@ff870000`。内核的 cdn-dp 已经在
`dp@fec00000` 下注册了 hdmi-codec 设备，所以只需要这张 machine card 即可，
`aplay -l` 会多出 `card X: dpsound [dp-sound]`。

注意：RK3399 的 `dmac_bus` 只有 **6 个物理 DMA 线程**，而每个启用的 I2S 控制器
在 probe 时就会占用 tx+rx 两个。原来 i2s0（本板未使用）+ i2s1（3.5mm）+ i2s2（HDMI）
正好占满 6 个，再加 spdif 就会导致 i2s2 的 rx 拿不到通道、`hdmi-sound` 直接
probe 失败（`ASoC: can't create pcm ... :-22`）。所以 DTB 里把未使用的
`i2s@ff880000` 改为 `disabled`，把线程让给 HDMI + DP + 3.5mm。

**USB-C 数据口（U 盘）**：Type-C 上的 dwc3（`fe800000.usb`）在 DTB 里固定为
`dr_mode = "host"`，保留 USB2 + USB3（tcphy0 usb3）两条通路，不再做 OTG 动态
角色切换。原因是这块板的内核里 extcon 通知会触发但不会真正把 dwc3 切到 host，
而用 unbind/bind 强行切换会破坏 extcon 通知链（出现 `0x00` 回调 trace）。固定
host 后 U 盘热插拔走原生 xHCI，稳定可用。

DP altmode 和 USB3 共用 tcphy0 的 lane：一次 DP 会话结束后 USB3 PHY 可能不会
自动恢复，U 盘会降速到 480M（USB2）。`99-station-p1-usb3-refresh.rules` 在
extcon 的 `change` uevent 时触发一次性服务 `station-p1-usb3-refresh.service`，
脚本只在 DP `1→0` 时重绑一次 dwc3（不轮询），让下一次插入的 U 盘恢复
USB3（5000M）。

代价：这个 Type-C 口固定为 host（不再支持 USB gadget/device 模式）。

## 10. 音频（HDMI / USB-C DP / 3.5mm）与电源键

已合并进 `install.sh`：

- **3.5mm 没声音**：主线下耳机检测不可靠，`Headphones` DAPM 开关默认关闭。
  `station-p1-audio.service` 开机把该开关强制打开，并拉满输出音量。
- **HDMI / DP 没声音**：桌面默认输出原本是 3.5mm。每个用户登录时由
  `station-p1-sink.py` 自动选择：HDMI 接着 → HDMI，否则 DP 接着 → DP，
  否则 → 3.5mm（与显示策略一致：两个都插时 HDMI 优先）。
- **电源键无效**：DTB 里原本没有 `gpio-keys` 节点。新 DTB 增加了
  `GPIO0_A5` 低电平有效的 `KEY_POWER`，按电源键由 systemd-logind 处理（默认关机）。

手动切换输出：

```bash
audio-output.sh hdmi      # 默认输出切到 HDMI
audio-output.sh dp        # 默认输出切到 USB-C DP
audio-output.sh analog    # 默认输出切到 3.5mm
audio-output.sh status    # 列出所有 sink
```

文件：

| 文件 | 说明 |
|---|---|
| `audio-power/station-p1-audio-fix.sh` | 强制打开耳机开关、拉满音量 |
| `audio-power/station-p1-audio.service` | 开机执行上面的脚本 |
| `audio-power/station-p1-sink.py` | 选择 PipeWire 默认 sink（HDMI/DP/模拟） |
| `audio-power/station-p1-sink.desktop` | 用户登录自动执行 |
| `audio-power/audio-output.sh` | 手动切换输出 |

## 11. 桌面工具：切换启动设备 / CPU 性能模式

`switch-boot/` 里两个小工具共用一个安装脚本，带菜单和桌面图标：

```bash
cd switch-boot
sudo bash install.sh          # 装两个工具到 /usr/local/bin + 应用菜单 + 桌面图标

sudo switch-boot.sh           # 菜单：1 M.2 / 2 TF / 3 eMMC / 4 默认 / q 退出
switch-boot.sh --status       # 看当前启动顺序
sudo switch-boot.sh --set nvme0|mmc1|mmc0|default [--no-reboot]

sudo cpu_perf.sh              # 六个核心 cpufreq governor -> performance
```

切换启动盘后 3 秒自动重启。原理是改 SPI 里的 U-Boot 环境变量 `boot_targets`；
如果 SPI env 是坏 CRC，会用 `default-env.txt` 重建，不依赖 `fw_setenv`。

CPU 性能模式是运行时设置，重启后恢复系统默认（`ondemand`）；只写
`scaling_governor`，不改频率上下限。桌面图标通过 polkit 免密运行（只对
`switch-boot.sh` 和 `cpu_perf.sh` 两个脚本）。

文件：

| 文件 | 说明 |
|---|---|
| `switch-boot/switch-boot.sh` | 启动盘主程序（菜单 + `--set/--status`） |
| `switch-boot/uboot_env.py` | 直接读写 SPI 里的 U-Boot env（含 CRC 校验/重建） |
| `switch-boot/default-env.txt` | U-Boot 默认环境（env 损坏时用来重建） |
| `switch-boot/switch-boot.desktop` | 「切换启动设备」桌面/菜单图标 |
| `switch-boot/cpu_perf.sh` | CPU 调频策略 → performance |
| `switch-boot/cpu-perf.desktop` | 「CPU 性能模式」桌面/菜单图标 |
| `switch-boot/49-switch-boot.rules` / `49-cpu-perf.rules` | polkit 免密规则 |
| `switch-boot/install.sh` | 两个工具的安装/卸载脚本 |

> 想从 eMMC 系统切回 M.2，eMMC 系统里也要装一份这个工具（两边各跑一次 `switch-boot/install.sh`）。

## 12. 视频硬解与 B 站播放

RK3399 的 VPU（`rkvdec`：H.264/HEVC/VP9；`hantro`：MPEG-2/VP8）走 V4L2 stateless，用户态通过 **VA-API**（`libva-v4l2-request`）提供给 mpv / Chromium / GStreamer。

### 一键硬解

```bash
sudo bash 一键硬解.sh
```

做四件事：

1. 安装 `meson/ninja/libva-dev/libdrm-dev`、GStreamer v4l2codecs 插件、`vainfo`、`ffmpeg`、`yt-dlp`
2. 编译安装 `libva-v4l2-request`（固定 commit `e912dc4`）
3. 内核启动参数设 **`cma=280M`**（4K HEVC 需要大块连续内存；重启生效）
4. 写 mpv / Chromium 配置：`LIBVA_DRIVER_NAME=v4l2_request`、Chromium 的 `--render-node-override=/dev/dri/renderD128`、低成本 HDR 色调映射、B 站 no-AV1 扩展

验证：`vainfo` 应列出 H264/HEVC/VP9/VP8/MPEG2；GStreamer 有 `v4l2slh264dec` 等。

### mpv

- 本地视频：`mpv 文件`（HEVC/H.264 自动硬解）
- B 站：桌面「播放B站」图标或 `mpv "链接"`，自动 **HEVC 优先、AVC 兜底**
- 1080p 需要 B 站 cookie：导出到 `~/bilibili-cookies.txt`，脚本会自动带上

### Chromium

- `--render-node-override` 是必须的（RK3399 的 render node 不在 PCI 总线上）
- `/etc/chromium.d/99-station-p1-vaapi` 会加载 **no-AV1 扩展**：对 B 站隐藏 AV1 支持，B 站就会改推 HEVC
- HEVC 8bit、H.264（≤ level 4.x）可硬解；**AVC level 5.1**（B 站 1080p 常见）Chromium 会拒绝 → 软解，此时用 mpv
- AV1 与 MPEG-2 High 没有硬件解码

### 一键锁定

```bash
sudo bash 一键锁定.sh
```

`apt-mark hold` 内核/DTB/U-Boot/BSP/firmware，关闭自动更新，并安装 apt 钩子：每次 apt 操作后自动校验/恢复 DTB、extlinux、DP/USB3/音频脚本等关键文件。

## 13. 注意

- 写入 U-Boot 期间不要断电，否则需要 Maskrom 恢复；
- 两块盘如果用同一镜像克隆，UUID 会相同，`install.sh` 会自动处理，也可以手动 `tune2fs -U`；
- 内核升级不会影响自定义 DTB（放在 `/boot/rk3399-roc-pc-plus-nvme.dtb` 稳定路径）；
- U-Boot 软件包只有 `FORCE_UBOOT_UPDATE=yes` 时才会重写 U-Boot，若执行过需重跑 `install.sh`。
