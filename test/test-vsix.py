"""Single-install archive checks (#95, #99). Never execute a synthetic engine."""

from pathlib import Path
import json
import runpy
import stat
import struct
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZipInfo

verify = runpy.run_path(str(Path(__file__).with_name("verify-vsix.py")))["verify"]


class ArchiveTests(unittest.TestCase):
    def check(self, *, package=None, omit=None, host=b"exports.activate = () => {}; /* default-src 'none' */",
              canvas_js=b"// JS", canvas_css=b"/* CSS */", count=2, sidecars=False):
        files = {"out/extension.js": host, "media/canvas.js": canvas_js, "media/canvas.css": canvas_css}
        header = bytearray(64)
        header[:6] = b"\x7fELF\x02\x01"
        struct.pack_into("<H", header, 18, 183)
        marker = bytes.fromhex("8b1202b96a612038727b930214d7a03213f5b9e6efae3318ee3b2dce24b36aae")
        data = (header + struct.pack("<Q", 104) + marker + struct.pack("<IIi", 6, 0, count)
                + b"vscforms-engine.dll\0System.Private.CoreLib.dll\0")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "test.vsix")
            with ZipFile(path, "w") as archive:
                archive.writestr("extension.vsixmanifest", '<PackageManifest><Identity TargetPlatform="linux-arm64"/></PackageManifest>')
                manifest = {"main": "./out/extension.js", **(package or {})}
                archive.writestr("extension/package.json", json.dumps(manifest))
                for name, content in files.items():
                    if name != omit:
                        archive.writestr("extension/" + name, content)
                engine = ZipInfo("extension/bin/linux-arm64/vscforms-engine")
                engine.external_attr = (stat.S_IFREG | 0o755) << 16
                archive.writestr(engine, data)
                if sidecars:
                    for suffix in (".dll", ".deps.json", ".runtimeconfig.json"):
                        archive.writestr(engine.filename + suffix, b"")
            with patch("platform.system", return_value="Darwin"):
                verify(path, "linux-arm64")

    def test_archive(self):
        self.check()
        for reason, change in [
            ("expected only", {"sidecars": True}),
            ("companion extensions", {"package": {"extensionDependencies": ["vendor.plugin"]}}),
            ("companion extensions", {"package": {"extensionPack": ["vendor.plugin"]}}),
            ("companion extension lookup", {"host": b"vscode.extensions.getExtension ('vendor.plugin')"}),
            ("entrypoint", {"omit": "out/extension.js"}),
            ("entrypoint", {"host": b""}),
            ("entrypoint", {"package": {"main": "../out/extension.js"}}),
            ("webview asset", {"omit": "media/canvas.js"}),
            ("webview asset", {"omit": "media/canvas.css"}),
            ("external network URL", {"canvas_js": b"fetch('https://example.invalid/font.woff2')"}),
            ("external network URL", {"canvas_css": b"background: url('https://cdn.example.invalid/a.png');"}),
            ("offline webview CSP", {"host": b"exports.activate = () => {};"}),
            ("empty self-contained", {"count": 0}),
        ]:
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, reason):
                self.check(**change)


if __name__ == "__main__":
    unittest.main()
