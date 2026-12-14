"""Regression for #95: a valid target with build output instead of publish output."""

from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile

with tempfile.TemporaryDirectory() as tmp:
    bad = Path(tmp, "broken.vsix")
    with ZipFile(bad, "w") as archive:
        archive.writestr(
            "extension.vsixmanifest",
            '<PackageManifest><Metadata><Identity TargetPlatform="linux-x64"/></Metadata></PackageManifest>',
        )
        archive.writestr("extension/package.json", "{}")
        for suffix in ["", ".dll", ".deps.json", ".runtimeconfig.json"]:
            archive.writestr("extension/bin/linux-x64/vscforms-engine" + suffix, b"")
    result = subprocess.run(
        [sys.executable, Path(__file__).with_name("verify-vsix.py"), bad, "linux-x64"],
        capture_output=True,
    )
    if (
        not result.returncode
        or b"expected only extension/bin/linux-x64/vscforms-engine" not in result.stderr
    ):
        sys.exit(f"Expected rejection of build output, got {result}")
    print("Rejected VSIX containing build output")
