#!/usr/bin/env python3
"""Extract the boot files for the downstream iOS target from a pinned ISO."""
import hashlib
import subprocess
import tempfile
from pathlib import Path

import pycdlib

ROOT = Path(__file__).resolve().parent.parent
IMAGE = "android-x86-9.0-r2.iso"
URL = "https://downloads.sourceforge.net/project/android-x86/Release%209.0/" + IMAGE
CHECKSUMS = {
    IMAGE: "91cedb534ba095a0c9b3eceede4147967fd27beea9bba640776f787dc3555021",
    "kernel": "bccab9f1bd3d8b50e878ec66f5ffe3651aba00c207d2f429fa5fa279a36fa62e",
    "initrd.img": "64cdfb033ddd01c75d32aa848179d606463001a52f25375d0252e1aceb7e66b0",
}


def verify(path):
    with path.open("rb") as stream:
        checksum = hashlib.file_digest(stream, "sha256").hexdigest()
    if checksum != CHECKSUMS[path.name]:
        raise RuntimeError(f"Unexpected checksum for {path.name}")


def main():
    assets = ROOT / "AndroidGuest"
    assets.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        image = assets / IMAGE
        if not image.is_file():
            image = Path(scratch) / IMAGE
            subprocess.run([
                "curl", "--fail", "--location", "--retry", "3", "--proto", "=https",
                "--proto-redir", "=https", "--output", str(image), URL,
            ], check=True)
        verify(image)
        iso = pycdlib.PyCdlib()
        iso.open(str(image))
        try:
            for filename in ("kernel", "initrd.img"):
                extracted = Path(scratch) / filename
                iso.get_file_from_iso(str(extracted), rr_path=f"/{filename}")
                verify(extracted)
                destination = assets / filename
                destination.write_bytes(extracted.read_bytes())
        finally:
            iso.close()


if __name__ == "__main__":
    main()
