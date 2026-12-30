#!/usr/bin/env python3
"""Minimal newc-cpio extractor (the ubi base image has no cpio binary).

Reads a cpio archive on stdin and writes regular files/directories under the
current directory.  Optional argv[1] = substring filter on member names.

    rpm2cpio pkg.rpm | python3 -I cpio_extract.py cpverify

Only what the acceptance suite needs is implemented: newc ("070701"), regular
files and directories; symlinks/devices/sockets are skipped.
"""
import os
import sys

REGULAR = 0o100000
DIR = 0o040000
FMT = 0o170000


def read_exact(f, n):
    b = f.read(n)
    if len(b) != n:
        raise EOFError("truncated cpio archive")
    return b


def main():
    filt = sys.argv[1] if len(sys.argv) > 1 else ""
    f = sys.stdin.buffer
    while True:
        magic = f.read(6)
        if not magic:
            break
        if magic != b"070701":
            sys.exit("cpio_extract: unsupported magic %r (need newc)" % magic)
        hdr = read_exact(f, 104)
        fields = [int(hdr[i:i + 8], 16) for i in range(0, 104, 8)]
        mode, filesize, namesize = fields[1], fields[6], fields[11]
        name = read_exact(f, namesize).rstrip(b"\0").decode("utf-8", "replace")
        read_exact(f, (-(110 + namesize)) % 4)          # align after header+name
        if name == "TRAILER!!!":
            break
        content = b""
        if filesize:
            content = read_exact(f, filesize)
        read_exact(f, (-filesize) % 4)                  # align after data
        if filt and filt not in name:
            continue
        dest = os.path.normpath(name.lstrip("./"))
        if not dest or dest.startswith(".."):
            continue
        if (mode & FMT) == DIR:
            os.makedirs(dest, exist_ok=True)
        elif (mode & FMT) == REGULAR:
            os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
            with open(dest, "wb") as out:
                out.write(content)
            os.chmod(dest, mode & 0o7777)
        # other member types intentionally skipped


if __name__ == "__main__":
    main()
