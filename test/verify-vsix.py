#!/usr/bin/env python3
"""Inspect the shipped ZIP, including cross-target builds. Run native engines in isolation."""

import argparse
import json
import os
from pathlib import Path
import platform
import stat
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZipFile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_engine(data, target):
    # Check the executable itself, not just its directory name.
    system, arch = target.split("-")
    if system == "linux":
        machine = 183 if arch == "arm64" else 62
        valid = (
            data.startswith(b"\x7fELF\x02\x01")
            and struct.unpack_from("<H", data, 18)[0] == machine
        )
    elif system == "darwin":
        cpu = 0x100000C if arch == "arm64" else 0x1000007
        valid = data.startswith(struct.pack("<II", 0xFEEDFACF, cpu))
    else:
        pe = struct.unpack_from("<I", data, 60)[0]
        valid = data.startswith(b"MZ") and data[pe : pe + 6] == b"PE\0\0\x64\x86"
    require(valid, f"wrong executable format or CPU for {target}")

    # .NET single-file apphost: the 8 bytes before the bundle signature point at
    # the embedded manifest. An ordinary build apphost has a zero offset.
    marker = data.find(
        bytes.fromhex(
            "8b1202b96a612038727b930214d7a03213f5b9e6efae3318ee3b2dce24b36aae"
        )
    )
    offset = struct.unpack_from("<Q", data, marker - 8)[0] if marker >= 8 else 0
    require(
        0 < offset < len(data)
        and b"vscforms-engine.dll" in data[offset:]
        and b"System.Private.CoreLib.dll" in data[offset:],
        "missing self-contained engine bundle",
    )


def verify(filename, target):
    name = "vscforms-engine" + (".exe" if target.startswith("win32") else "")
    expected = f"extension/bin/{target}/{name}"
    with ZipFile(filename) as archive:
        identity = ET.fromstring(archive.read("extension.vsixmanifest")).find(
            ".//{*}Identity"
        )
        require(identity.get("TargetPlatform") == target, "wrong VSIX TargetPlatform")
        package = json.loads(archive.read("extension/package.json"))
        require(
            not package.get("extensionDependencies")
            and not package.get("extensionPack"),
            "design must not require companion extensions",
        )
        engines = [
            p
            for p in archive.namelist()
            if not p.endswith("/")
            and (
                p.startswith("extension/bin/")
                or Path(p).name.startswith("vscforms-engine")
            )
        ]
        require(engines == [expected], f"expected only {expected}, found {engines}")
        mode = archive.getinfo(expected).external_attr >> 16
        require(
            stat.S_ISREG(mode) and mode & stat.S_IXUSR,
            "engine is not an executable file",
        )
        data = archive.read(expected)
        check_engine(data, target)
    print(f"{target}: {expected} ({len(data)} bytes, mode {mode:o})")

    cpu = {"aarch64": "arm64", "x86_64": "x64", "amd64": "x64"}.get(
        platform.machine().lower(), platform.machine()
    )
    system = {"Windows": "win32"}.get(platform.system(), platform.system().lower())
    if target != f"{system}-{cpu}":
        print("Cross-target: archive checks only; execution requires a matching host")
        return
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp, name)
        exe.write_bytes(data)
        exe.chmod(stat.S_IMODE(mode))
        env = dict(
            os.environ, PATH=tmp, DOTNET_ROOT=tmp, DOTNET_BUNDLE_EXTRACT_BASE_DIR=tmp
        )
        result = subprocess.run(
            [str(exe)],
            cwd=tmp,
            env=env,
            input=b'{"id":1,"cmd":"ping"}\n',
            stdout=subprocess.PIPE,
            check=True,
            timeout=30,
        )
        response = json.loads(result.stdout)
        require(response["id"] == 1 and response["ok"] is True, "engine ping failed")
        print("Extracted engine ping OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file")
    parser.add_argument(
        "target",
        choices=["linux-x64", "linux-arm64", "win32-x64", "darwin-x64", "darwin-arm64"],
    )
    args = parser.parse_args()
    verify(args.file, args.target)
