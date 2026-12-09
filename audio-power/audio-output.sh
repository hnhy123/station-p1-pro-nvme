#!/bin/bash
# 切换默认音频输出：hdmi / dp / analog / status
exec /usr/bin/python3 /usr/local/bin/station-p1-sink.py "${1:-auto}"
