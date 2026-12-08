#!/usr/bin/env python3
"""读写 RK3399（Station P1 Pro）SPI flash 里的 U-Boot 环境变量。

布局由 Armbian 的 U-Boot 决定：
    SPI NOR /dev/mtd0，env 位于 0x3F8000，大小 0x8000（32 KiB）
格式：u32 CRC32(LE) + 0x7FFC 字节的 "key=value\\0..." 数据。

用法：
    uboot_env.py get KEY
    uboot_env.py dump
    uboot_env.py set KEY VALUE [KEY VALUE ...]
"""
import argparse
import os
import struct
import sys
import zlib

ENV_DEV = "/dev/mtdblock0"
ENV_OFF = 0x3F8000
ENV_SIZE = 0x8000
DEFAULT_TEXT = "/usr/local/share/switch-boot/default-env.txt"


def read_blob():
    with open(ENV_DEV, "rb", buffering=0) as f:
        f.seek(ENV_OFF)
        return f.read(ENV_SIZE)


def parse(blob):
    """返回 key=value 列表；CRC 不对返回 None。"""
    if len(blob) != ENV_SIZE:
        return None
    crc, = struct.unpack("<I", blob[:4])
    body = blob[4:]
    if (zlib.crc32(body) & 0xFFFFFFFF) != crc:
        return None
    items = []
    for part in body.split(b"\0"):
        if not part:
            break
        items.append(part.decode("utf-8", "replace"))
    return items


def load():
    items = parse(read_blob())
    if items is None:
        # SPI env 无效（例如被擦成 0x00/0xFF）：用内置默认值重建
        if not os.path.exists(DEFAULT_TEXT):
            sys.exit("环境变量区无效，且缺少默认值文件 %s" % DEFAULT_TEXT)
        items = []
        with open(DEFAULT_TEXT, encoding="utf-8") as f:
            for line in f:
                line = line.rstrip("\n")
                if "=" in line:
                    items.append(line)
        sys.stderr.write("SPI 里的 U-Boot 环境无效，使用内置默认值重建\n")
    return items


def build(items):
    body = b"".join(x.encode() + b"\0" for x in items) + b"\0"
    if len(body) > ENV_SIZE - 4:
        sys.exit("环境变量太大")
    body = body + b"\0" * (ENV_SIZE - 4 - len(body))
    crc = zlib.crc32(body) & 0xFFFFFFFF
    return struct.pack("<I", crc) + body


def write(blob):
    with open(ENV_DEV, "r+b", buffering=0) as f:
        f.seek(ENV_OFF)
        f.write(blob)
        f.flush()
        os.fsync(f.fileno())


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("get")
    g.add_argument("key")
    sub.add_parser("dump")
    s = sub.add_parser("set")
    s.add_argument("pairs", nargs="+")
    a = ap.parse_args()

    items = load()

    if a.cmd == "get":
        for x in items:
            if x.startswith(a.key + "="):
                print(x.split("=", 1)[1])
                return
        sys.exit(1)

    if a.cmd == "dump":
        print("\n".join(items))
        return

    # set: 成对参数
    if len(a.pairs) % 2:
        sys.exit("set 需要 KEY VALUE 成对出现")
    for i in range(0, len(a.pairs), 2):
        k, v = a.pairs[i], a.pairs[i + 1]
        for idx, x in enumerate(items):
            if x.startswith(k + "="):
                items[idx] = "%s=%s" % (k, v)
                break
        else:
            items.append("%s=%s" % (k, v))
    write(build(items))


if __name__ == "__main__":
    main()
