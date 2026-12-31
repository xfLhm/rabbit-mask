#!/usr/bin/env python3
"""Atomically exchange two application bundles on the same filesystem."""

import ctypes
import errno
import os
import sys

RENAME_SWAP = 0x2


def fail(message: str) -> None:
    print(f"swap_apps: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    if len(sys.argv) != 3:
        fail("用法：swap_apps.py <候选或回退应用> <安装应用>")
    candidate, installed = (os.path.abspath(path) for path in sys.argv[1:3])
    if candidate == installed:
        fail("交换路径相同")
    for path in (candidate, installed):
        if os.path.islink(path) or not os.path.isdir(path):
            fail(f"不是普通的 .app 目录：{path}")
    if os.stat(candidate).st_dev != os.stat(installed).st_dev:
        fail("两个应用不在同一文件系统，无法原子交换")

    libc = ctypes.CDLL(None, use_errno=True)
    renamex_np = libc.renamex_np
    renamex_np.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    renamex_np.restype = ctypes.c_int
    if renamex_np(os.fsencode(candidate), os.fsencode(installed), RENAME_SWAP) != 0:
        code = ctypes.get_errno()
        fail(f"原子交换失败：{os.strerror(code)}")


if __name__ == "__main__":
    main()
