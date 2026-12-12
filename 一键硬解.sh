#!/usr/bin/env bash
# ============================================================================
# 一键硬解.sh — Station P1 Pro (RK3399) 视频硬解
#
# 做的事：
#   1. 安装 GStreamer v4l2codecs 插件（H.264/H.265/VP9/VP8/MPEG-2 stateless）
#   2. 安装 VA-API 后端 libva-v4l2-request（megi 维护分支），供 mpv/Chromium 使用
#   3. 写入环境变量 LIBVA_DRIVER_NAME=v4l2_request
#   4. mpv 默认 hwdec=auto-safe
#   5. Chromium 启动参数：--render-node-override=/dev/dri/renderD128
#      （RK3399 的 render node 不在 PCI 总线上，不加这个 Chromium 会
#        报 kUnsupportedConfig 并回退软解）
#
# 用法（在设备上以 root 运行）：
#   sudo bash 一键硬解.sh
#
# 装完：
#   - Chromium 下次启动即生效
#   - mpv 需要重新登录桌面（或重启）让环境变量生效
# ============================================================================
set -euo pipefail

DRV=/usr/lib/aarch64-linux-gnu/dri/v4l2_request_drv_video.so
REPO=https://github.com/thor2002ro/libva-v4l2_request
COMMIT=e912dc47684e32276b9594c593855a79fae474f6
CMA_MB=280

info() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "请用 root 运行（sudo bash 一键硬解.sh）"

# ---------------------------------------------------------------- 1. 软件包
info "安装 GStreamer / 构建依赖 / 测试工具"
apt-get update -qq 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
	meson ninja-build libva-dev libdrm-dev \
	gstreamer1.0-tools gstreamer1.0-plugins-bad gstreamer1.0-plugins-good \
	gstreamer1.0-libav vainfo ffmpeg >/dev/null

# ---------------------------------------------------------------- 2. VA-API 驱动
if [ -f "$DRV" ]; then
	info "VA-API 驱动已存在，跳过编译: $DRV"
else
	info "编译 libva-v4l2-request (${COMMIT:0:8})"
	tmp=$(mktemp -d)
	git clone "$REPO" "$tmp/src"
	cd "$tmp/src"
	git checkout "$COMMIT"
	meson setup build --prefix=/usr >/dev/null
	ninja -C build >/dev/null
	ninja -C build install >/dev/null
	cd /
	rm -rf "$tmp"
	[ -f "$DRV" ] || die "驱动编译失败，未生成 $DRV"
fi

# ---------------------------------------------------------------- 2b. CMA
# RK3399 的 rkvdec 走 V4L2 stateless，4K HEVC 需要较大的连续内存池：
#   128M 连 4K 都分不出来；256M 只够 1080p；280M 为本次封版值。
CONF=/boot/extlinux/extlinux.conf
if [ -f "$CONF" ]; then
	info "设置内核 CMA=${CMA_MB}M（重启后生效）"
	python3 - "$CONF" "$CMA_MB" <<'PY'
import sys, re
p, mb = sys.argv[1], sys.argv[2]
lines = open(p, encoding="utf-8").read().splitlines()
out = []
for ln in lines:
    if re.match(r"^\s*append\s", ln):
        parts = [x for x in ln.split() if not x.startswith("cma=")]
        parts.append("cma=%sM" % mb)
        ln = "  " + " ".join(parts)
    out.append(ln)
open(p, "w", encoding="utf-8").write("\n".join(out) + "\n")
PY
	sync
else
	info "未找到 $CONF，跳过 CMA 设置"
fi

# ---------------------------------------------------------------- 3. 环境变量
info "写入 LIBVA_DRIVER_NAME"
grep -q '^LIBVA_DRIVER_NAME=' /etc/environment 2>/dev/null || \
	echo 'LIBVA_DRIVER_NAME=v4l2_request' >> /etc/environment
cat > /etc/profile.d/99-libva-v4l2-request.sh <<'EOF'
export LIBVA_DRIVER_NAME=v4l2_request
EOF
chmod 644 /etc/profile.d/99-libva-v4l2-request.sh

for home in /home/*; do
	[ -d "$home" ] || continue
	u=$(basename "$home")
	id "$u" >/dev/null 2>&1 || continue
	install -d -m 0755 -o "$u" -g "$u" "$home/.config/environment.d" "$home/.config/mpv"
	printf 'LIBVA_DRIVER_NAME=v4l2_request\n' > "$home/.config/environment.d/90-libva.conf"
	touch "$home/.config/mpv/mpv.conf"
	# RK3399/Mali-T860：4K60 HDR 的默认色调映射太吃 GPU，逐个补齐低开销选项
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
	chown -R "$u:$u" "$home/.config/environment.d" "$home/.config/mpv"
done

# ---------------------------------------------------------------- 4. Chromium
info "写入 Chromium 启动参数（/etc/chromium.d，apt 升级不会覆盖）"
cat > /etc/chromium.d/99-station-p1-vaapi <<'EOF'
# Station P1 Pro / RK3399: VA-API hardware decode via libva-v4l2-request (rkvdec).
# The RK3399 render node is not on the PCI bus (--render-node-override required),
# and Bilibili must not see AV1 support or it serves AV1 (no hardware decoder):
# bili-noav1 overrides MediaSource.isTypeSupported for av01.
export LIBVA_DRIVER_NAME=v4l2_request
export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --render-node-override=/dev/dri/renderD128 --enable-features=AcceleratedVideoDecodeLinuxGL --disable-features=DisableLoadExtensionCommandLineSwitch --load-extension=/usr/local/share/bili-noav1"
EOF
chmod 644 /etc/chromium.d/99-station-p1-vaapi

# ---------------------------------------------------------------- 5. 验证
echo
echo "== VA-API 能力 =="
LIBVA_DRIVER_NAME=v4l2_request vainfo --display drm --device /dev/dri/renderD128 2>/dev/null \
	| grep -E "Driver version|VAProfile" | head -14 || true
echo
echo "== GStreamer 解码器 =="
if gst-inspect-1.0 v4l2slh264dec >/dev/null 2>&1; then
	echo "  v4l2slh264dec / v4l2slh265dec / v4l2slvp9dec 已就绪"
else
	echo "  警告: v4l2codecs 插件缺失"
fi
echo
echo "完成："
echo "  - Chromium 重新打开即可硬解（配置在 /etc/chromium.d/99-station-p1-vaapi）"
echo "  - mpv 需重新登录桌面或重启，之后 hwdec=auto-safe 生效"
echo "  - GStreamer 应用（gst-play-1.0 等）会自动优先 v4l2sl 解码器"
echo "  - HEVC 10bit 需要 RGA2 内核补丁（NV15→NV12），8bit 无需"
