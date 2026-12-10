#!/usr/bin/env python3
"""Build the offline Android guest and its preinstalled demo."""
import hashlib
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile

import pycdlib

ROOT = Path(__file__).resolve().parent.parent
IMAGE = "android-x86-9.0-r2.iso"
URL = "https://downloads.sourceforge.net/project/android-x86/Release%209.0/" + IMAGE
CHECKSUMS = {
    IMAGE: "91cedb534ba095a0c9b3eceede4147967fd27beea9bba640776f787dc3555021",
    "kernel": "bccab9f1bd3d8b50e878ec66f5ffe3651aba00c207d2f429fa5fa279a36fa62e",
    "initrd.img": "64cdfb033ddd01c75d32aa848179d606463001a52f25375d0252e1aceb7e66b0",
}
GUEST_ISO = "android-local-guest.iso"
DEMO = ROOT / "GuestDemo"
DEMO_DIR = "/priv-app/LocalDemo"
DEMO_PATH = f"{DEMO_DIR}/LocalDemo.apk"

# The upstream ISO contains a Google apps bundle. Remove those packages and
# the guest package installer from the offline demo image. Android 9's
# required framework shared libraries remain in the image.
OMITTED_APPS = {
    "/app": (
        "Chrome", "Development", "Gmail2", "GoogleCalendarSyncAdapter",
        "GoogleContactsSyncAdapter", "GooglePrintRecommendationService", "TermOnePlus",
        "WebViewGoogle",
    ),
    "/priv-app": (
        "AnalyticsService", "GmsCore", "GmsCoreSetup", "GoogleBackupTransport",
        "GoogleFeedback", "GoogleLoginService",
        "GoogleOneTimeInitializer", "GooglePackageInstaller", "GooglePartnerSetup",
        "GoogleRestore", "GoogleServicesFramework", "Phonesky", "SetupWizard", "Taskbar",
        "Velvet",
    ),
}


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def verify(path):
    with path.open("rb") as stream:
        checksum = hashlib.file_digest(stream, "sha256").hexdigest()
    if checksum != CHECKSUMS[path.name]:
        raise RuntimeError(f"Unexpected checksum for {path.name}")


def build_demo(work):
    sdk = Path(os.environ["ANDROID_SDK_ROOT"])
    platform = sdk / "platforms/android-35/android.jar"
    tools = sdk / "build-tools/34.0.0"
    if not platform.is_file() or not (tools / "d8").is_file():
        raise RuntimeError("Install Android SDK platform 35 and build-tools 34.0.0")

    classes = work / "classes"
    classes.mkdir()
    run("javac", "--release", "8", "-classpath", platform, "-d", classes,
        *sorted(DEMO.glob("*.java")))
    run(tools / "d8", "--min-api", "23", "--lib", platform, "--output", work,
        *sorted(classes.rglob("*.class")))
    unsigned = work / "unsigned.apk"
    run(tools / "aapt2", "link", "-I", platform, "--manifest",
        DEMO / "AndroidManifest.xml", "-o", unsigned)
    with ZipFile(unsigned, "a") as apk:
        apk.write(work / "classes.dex", "classes.dex")
    aligned = work / "aligned.apk"
    run(tools / "zipalign", "-f", "4", unsigned, aligned)

    # The key signs only this isolated, preinstalled demo. It is never shipped.
    key = work / "demo.p12"
    run("keytool", "-genkeypair", "-storetype", "PKCS12", "-keystore", key,
        "-storepass", "local-demo", "-alias", "demo", "-dname", "CN=Android Local Demo",
        "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000")
    signed = work / "LocalDemo.apk"
    run(tools / "apksigner", "sign", "--ks", key, "--ks-pass", "pass:local-demo",
        "--out", signed, aligned)
    run(tools / "apksigner", "verify", "--min-sdk-version", "23", signed)
    return signed


def debugfs(image, command, write=False):
    flags = ("-w",) if write else ()
    result = run("debugfs", *flags, "-R", command, image,
                 capture_output=True, text=True)
    return result.stdout


def directory_entries(image, directory):
    for line in debugfs(image, f"ls -p {directory}").splitlines():
        entry = line.split("/")
        if len(entry) > 5 and entry[5] not in (".", "..", ""):
            yield entry[5], entry[2].startswith("04")


def remove_tree(image, directory):
    for name, is_directory in list(directory_entries(image, directory)):
        path = f"{directory}/{name}"
        if is_directory:
            remove_tree(image, path)
        else:
            debugfs(image, f"rm {path}", write=True)
    debugfs(image, f"rmdir {directory}", write=True)


def prepare_system(work, demo):
    tree = work / "squashfs"
    run("unsquashfs", "-processors", "2", "-d", tree, work / "system.sfs")
    image = tree / "system.img"
    for parent, omitted in OMITTED_APPS.items():
        for name in omitted:
            remove_tree(image, f"{parent}/{name}")
        if set(omitted).intersection(name for name, _ in directory_entries(image, parent)):
            raise RuntimeError(f"An excluded APK remains under {parent}")

    context = work / "system_file.context"
    context.write_bytes(b"u:object_r:system_file:s0\0")
    debugfs(image, f"mkdir {DEMO_DIR}", write=True)
    debugfs(image, f'write "{demo}" {DEMO_PATH}', write=True)
    debugfs(image, f"set_inode_field {DEMO_PATH} mode 0100644", write=True)
    for path in (DEMO_DIR, DEMO_PATH):
        debugfs(image, f'ea_set -f "{context}" {path} security.selinux', write=True)

    extracted = work / "embedded.apk"
    debugfs(image, f'dump {DEMO_PATH} "{extracted}"')
    if extracted.read_bytes() != demo.read_bytes():
        raise RuntimeError("The preinstalled demo does not match the signed APK")
    run("e2fsck", "-fn", image)
    output = work / "patched-system.sfs"
    # The pinned Android-x86 kernel has SquashFS zlib support only.
    run("mksquashfs", tree, output, "-noappend", "-comp", "gzip", "-b", "131072",
        "-all-root", "-processors", "2")
    return output


def main():
    assets = ROOT / "AndroidGuest"
    assets.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="android-local-") as scratch:
        work = Path(scratch)
        demo = build_demo(work)
        image = assets / IMAGE
        if not image.is_file():
            image = work / IMAGE
            run("curl", "--fail", "--location", "--retry", "3", "--proto", "=https",
                "--proto-redir", "=https", "--output", image, URL)
        verify(image)
        upstream = pycdlib.PyCdlib()
        upstream.open(str(image))
        try:
            for name in ("kernel", "initrd.img", "ramdisk.img", "system.sfs"):
                upstream.get_file_from_iso(str(work / name), rr_path=f"/{name}")
        finally:
            upstream.close()
        for name in ("kernel", "initrd.img"):
            verify(work / name)

        system = prepare_system(work, demo)
        guest = pycdlib.PyCdlib()
        guest.new(interchange_level=3, rock_ridge="1.09", vol_ident="ANDROID_LOCAL")
        try:
            guest.add_file(str(work / "ramdisk.img"), "/RAMDISK.IMG;1", rr_name="ramdisk.img")
            guest.add_file(str(system), "/SYSTEM.SFS;1", rr_name="system.sfs")
            guest.write(str(work / GUEST_ISO))
        finally:
            guest.close()
        for name in ("kernel", "initrd.img", GUEST_ISO):
            temporary = assets / f".{name}.tmp"
            shutil.copyfile(work / name, temporary)
            temporary.replace(assets / name)


if __name__ == "__main__":
    main()
