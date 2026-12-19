#!/usr/bin/env python3
"""Inspect the shipped ZIP, including cross-target builds. Run native engines in isolation."""

import argparse
import json
import os
from pathlib import Path
import platform
import re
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
    # the embedded manifest (major_version: uint32, minor_version: uint32, file_count: int32).
    # An ordinary build apphost has a zero offset; a corrupt/empty bundle has file_count <= 0.
    marker = data.find(
        bytes.fromhex(
            "8b1202b96a612038727b930214d7a03213f5b9e6efae3318ee3b2dce24b36aae"
        )
    )
    offset = struct.unpack_from("<Q", data, marker - 8)[0] if marker >= 8 else 0
    require(
        0 < offset and offset + 12 <= len(data),
        "missing self-contained engine bundle",
    )
    major, _minor, file_count = struct.unpack_from("<IIi", data, offset)
    require(
        major >= 1
        and file_count > 0
        and b"vscforms-engine.dll" in data[offset:]
        and b"System.Private.CoreLib.dll" in data[offset:],
        "missing or empty self-contained engine bundle",
    )


def verify(filename, target):
    name = "vscforms-engine" + (".exe" if target.startswith("win32") else "")
    expected = f"extension/bin/{target}/{name}"
    with ZipFile(filename) as archive:
        names = set(archive.namelist())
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
        main_entry = "extension/out/extension.js"
        require(
            package.get("main") in ("./out/extension.js", "out/extension.js")
            and main_entry in names
            and archive.getinfo(main_entry).file_size > 0,
            f"missing or empty extension entrypoint {main_entry or '(unset)'}",
        )
        for asset in ("extension/media/canvas.js", "extension/media/canvas.css"):
            require(
                asset in names and archive.getinfo(asset).file_size > 0,
                f"missing or empty webview asset {asset}",
            )
            urls = [
                u
                for u in re.findall(rb"https?://[^\s\"'<>)]+", archive.read(asset))
                if u != b"http://www.w3.org/2000/svg"
            ]
            require(not urls, f"external network URL forbidden in {asset}: {urls[:1]!r}")
        for js_name in sorted(n for n in names if n.startswith("extension/out/") and n.endswith(".js")):
            js_data = archive.read(js_name)
            require(
                not re.search(rb"\bextensions\s*\.\s*getExtension\s*\(", js_data),
                f"companion extension lookup forbidden in {js_name}",
            )
        require(
            b"default-src 'none'" in archive.read(main_entry),
            f"offline webview CSP missing default-src 'none' in {main_entry}",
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
