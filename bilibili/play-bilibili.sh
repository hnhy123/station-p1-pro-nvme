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
