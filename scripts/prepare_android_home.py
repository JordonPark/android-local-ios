#!/usr/bin/env python3
"""Capture and validate a booted Android launcher for the iOS interpreter."""
import argparse
import json
import socket
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "AndroidGuest"
STATE = ASSETS / "android-home.state"
REFERENCE = ASSETS / "android-home-reference.ppm"
DEMO_PACKAGE = "com.jordonpark.androidlocal.demo"
DEMO = f"{DEMO_PACKAGE}/.DemoActivity"
HOME = "am start -W -a android.intent.action.MAIN -c android.intent.category.HOME"
ACTIVE_HOME = b"com.android.launcher3/"
# Match UTMApp.configureAndroid. These are guest pixels, not iPhone display points.
DISPLAY_WIDTH = 600
DISPLAY_HEIGHT = 1200
DISPLAY_DENSITY = 240
DISPLAY_MODE = f"{DISPLAY_WIDTH}x{DISPLAY_HEIGHT}"
KERNEL_ARGS = ("root=/dev/ram0 vmalloc=192M quiet SETUPWIZARD=0 SRC= DATA="
               " console=ttyS0 tsc=unstable clocksource=acpi_pm nolapic_timer nohz=off highres=off"
               f" video=Virtual-1:{DISPLAY_MODE}")


def qemu_arguments(qemu, firmware, work, capture, state):
    # Keep the emulated hardware matched to UTMApp.configureAndroid.
    accel = "kvm,kernel-irqchip=split" if capture else "tcg,tb-size=64"
    cpu = "Nehalem,-lm,kvm=off" if capture else "Nehalem,-lm"
    iso = ASSETS / "android-local-guest.iso"
    args = [
        qemu, "-L", firmware, "-nodefaults", "-vga", "none", "-nic", "none",
        "-display", "none", "-device", "VGA",
        "-global", f"VGA.xres={DISPLAY_WIDTH}", "-global", f"VGA.yres={DISPLAY_HEIGHT}",
        "-machine", "pc-q35-10.0,vmport=off,i8042=off,hpet=off",
        "-accel", accel, "-cpu", cpu, "-smp", "cpus=1,sockets=1,cores=1,threads=1",
        "-m", "1024", "-global", "PIIX4_PM.disable_s3=1",
        "-global", "ICH9-LPC.disable_s3=1", "-usb",
        "-device", "usb-tablet,bus=usb-bus.0",
        "-device", "usb-mouse,bus=usb-bus.0",
        "-device", "usb-kbd,bus=usb-bus.0",
        "-kernel", ASSETS / "kernel", "-initrd", ASSETS / "initrd.img",
        "-device", "ide-cd,bus=ide.0,drive=driveandroid",
        "-drive", f"if=none,media=cdrom,id=driveandroid,file.filename={iso},file.locking=off,readonly=on",
        "-snapshot", "-append", KERNEL_ARGS,
        "-serial", f"unix:{work / 'serial'},server=on,wait=off",
        "-qmp", f"unix:{work / 'qmp'},server=on,wait=off",
    ]
    if not capture:
        args += ["-S", "-incoming", f"file:{state}"]
    return args


def connect(vm, path):
    deadline = time.monotonic() + 20
    while vm.poll() is None and time.monotonic() < deadline:
        with socket.socket(socket.AF_UNIX) as stream:
            stream.settimeout(5)
            try:
                stream.connect(str(path))
                return stream.dup()
            except (FileNotFoundError, ConnectionRefusedError):
                time.sleep(0.1)
    raise RuntimeError(f"QEMU did not open {path.name}")


class Monitor:
    def __init__(self, stream):
        self.stream = stream
        self.stream.readline()
        self.command("qmp_capabilities")

    def command(self, name, **arguments):
        self.stream.write(json.dumps({"execute": name, "arguments": arguments}).encode() + b"\n")
        self.stream.flush()
        for line in self.stream:
            reply = json.loads(line)
            if "error" in reply:
                raise RuntimeError(reply["error"]["desc"])
            if "return" in reply:
                return reply["return"]
        raise EOFError("QEMU closed its monitor")


class Console:
    def __init__(self, stream):
        self.stream = stream
        self.stream.settimeout(1)
        self.stream.sendall(b"\n")

    def read_until(self, marker, seconds):
        output = bytearray()
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                block = self.stream.recv(65536)
            except TimeoutError:
                continue
            if not block:
                raise EOFError("QEMU closed the guest console")
            output.extend(block)
            if marker in output:
                return bytes(output)
        raise TimeoutError(f"Guest output did not include {marker!r}. Last output: {output[-1000:]!r}")

    def command(self, command, seconds=60):
        # The marker expands inside the guest shell so the echoed input cannot match it.
        self.stream.sendall((command + "; printf '\\nandroid_check_%s\\n' $((40+2))\n").encode())
        return self.read_until(b"\nandroid_check_42\r", seconds)


def require(output, marker):
    if marker not in output:
        raise RuntimeError(f"Expected {marker!r} from Android. Last output: {output[-1000:]!r}")


def frame(monitor, work, filename):
    path = work / filename
    monitor.command("screendump", filename=str(path))
    pixels = path.read_bytes()
    if not pixels.startswith(b"P6\n") or len(pixels) < 1024:
        raise RuntimeError("QEMU did not return an Android display frame")
    return pixels


def has_home_background(frame_data):
    # Sample the stock purple wallpaper between the launcher's search bar and dock.
    _, dimensions, _, pixels = frame_data.split(b"\n", 3)
    width, height = map(int, dimensions.split())
    if (width, height) != (DISPLAY_WIDTH, DISPLAY_HEIGHT) or len(pixels) != width * height * 3:
        return False
    samples = []
    for row in range(3, 7):
        for column in range(3, 8):
            offset = 3 * (height * row // 10 * width + width * column // 10)
            red, green, blue = pixels[offset:offset + 3]
            samples.append(blue - green > 32 and red - green > 4)
    return sum(samples) >= 15


def capture_home_frame(monitor, work):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        reference = frame(monitor, work, "reference.ppm")
        if has_home_background(reference):
            return reference
        time.sleep(0.5)
    raise RuntimeError("Android did not draw the portrait launcher with its wallpaper")


def capture(console, monitor, work, state):
    console.read_until(b"console:/ #", 90)
    console.command('while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done', 180)
    require(console.command("wm size"), f"Physical size: {DISPLAY_MODE}".encode())
    console.command(f"wm density {DISPLAY_DENSITY}; settings put system screen_off_timeout 1800000")
    require(console.command("wm density"), f"Override density: {DISPLAY_DENSITY}".encode())
    # Warm the demo while leaving the running launcher and wallpaper service intact.
    # The offline image contains a fixed package set and has no app updates.
    console.command("setprop pm.dexopt.disable_bg_dexopt true; "
                    "cmd jobscheduler cancel android 801; cmd jobscheduler cancel android 800")
    require(console.command(f"cmd package compile -m speed {DEMO_PACKAGE}", 120), b"Success")
    print("Finished Local Demo precompilation.", flush=True)
    console.command("settings put global window_animation_scale 0; "
                    "settings put global transition_animation_scale 0; "
                    "settings put global animator_duration_scale 0")
    require(console.command(f"am start -W -n {DEMO}"), b"Status: ok")
    console.command(f"am start -n {DEMO_PACKAGE}/.WallpaperSetupActivity")
    require(console.command(
        """for attempt in $(seq 1 20); do
            result=$(logcat -d -s LocalWallpaperSetup:I '*:S')
            case "$result" in *'Stock wallpaper installed'*) break ;; esac
            sleep 1
        done
        echo "$result" """,
        30,
    ), b"Stock wallpaper installed")
    require(console.command(HOME), ACTIVE_HOME)
    require(console.command("dumpsys activity activities | grep mResumedActivity"), ACTIVE_HOME)
    console.command("while pidof dex2oat >/dev/null; do sleep 1; done", 120)
    reference = capture_home_frame(monitor, work)
    # Save a running state so an early QMP 'cont' on iOS also resumes after loading.
    monitor.command("migrate-set-parameters", **{"downtime-limit": 10000, "max-bandwidth": 2000000000})
    monitor.command("migrate", uri=f"file:{state}")
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        result = monitor.command("query-migrate")
        if result["status"] == "completed":
            return reference
        if result["status"] in {"failed", "cancelled"}:
            raise RuntimeError(result)
        time.sleep(0.2)
    raise TimeoutError("Saving the Android home state timed out")


def validate(console, monitor, work, reference, check_demo):
    started = time.monotonic()
    monitor.command("cont")
    while not monitor.command("query-status")["running"]:
        if time.monotonic() - started > 30:
            raise TimeoutError("QEMU did not resume the saved Android home")
        time.sleep(0.1)
    restored = frame(monitor, work, "home.ppm")
    if not has_home_background(restored):
        raise RuntimeError("The restored Android launcher is missing its portrait display or wallpaper")
    # Allow the status clock and minor launcher animations to differ.
    baseline = reference[::16]
    different = sum(a != b for a, b in zip(baseline, restored[::16]))
    if len(restored) != len(reference) or different > len(baseline) * 0.1:
        raise RuntimeError("The restored display does not match the captured Android launcher")
    print(f"Restored Android display in {time.monotonic() - started:.2f}s after connecting QMP.", flush=True)
    if check_demo:
        require(console.command(f"am start -W -n {DEMO}", 240), b"Status: ok")
        print("Local Demo launched on the interpreter.", flush=True)


def run(qemu, firmware, state, reference=None, check_demo=True):
    capture_state = reference is None
    # Keep Unix socket paths short enough for macOS and Linux.
    with tempfile.TemporaryDirectory(prefix="android-home-", dir="/tmp") as scratch:
        work = Path(scratch)
        log = work / "qemu.log"
        with log.open("wb") as output, subprocess.Popen(
            qemu_arguments(qemu, firmware, work, capture_state, state),
            stdout=output, stderr=subprocess.STDOUT,
        ) as vm:
            try:
                with connect(vm, work / "serial") as serial, connect(vm, work / "qmp") as qmp:
                    qmp.settimeout(45)
                    with qmp.makefile("rwb") as stream:
                        monitor = Monitor(stream)
                        console = Console(serial)
                        if capture_state:
                            reference = capture(console, monitor, work, state)
                        else:
                            validate(console, monitor, work, reference, check_demo)
                        monitor.command("quit")
                        vm.wait(timeout=10)
                        return reference
            except BaseException:
                vm.terminate()
                raise
            finally:
                if vm.poll() is None:
                    try:
                        vm.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        vm.kill()
                if log.stat().st_size:
                    print(log.read_text(errors="replace"), end="")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--capture-qemu", type=Path)
    parser.add_argument("--interpreter-qemu", type=Path, required=True)
    parser.add_argument("--firmware", type=Path, required=True)
    args = parser.parse_args()

    interpreter = args.interpreter_qemu.resolve()
    firmware = args.firmware.resolve()
    if args.capture_qemu is None:
        run(interpreter, firmware, STATE, REFERENCE.read_bytes())
        return

    pending = STATE.with_suffix(".state.tmp")
    pending.unlink(missing_ok=True)
    try:
        reference = run(args.capture_qemu.resolve(), firmware, pending)
        # Check portability here. The ARM threaded interpreter runs the demo test on macOS.
        run(interpreter, firmware, pending, reference, check_demo=False)
        pending.replace(STATE)
        REFERENCE.write_bytes(reference)
    finally:
        pending.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
