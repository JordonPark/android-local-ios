#!/usr/bin/env bash
# Build the Linux capture tool and a no-JIT verifier from the iOS QEMU release.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/patches/sources"
mkdir -p "$1"
cd "$1"
work=$PWD
source_name=$(basename "$QEMU_SRC" .tar.xz)
archive="$source_name.tar.xz"
checksum=f1d7357547a71ae3339a115d5c8f2b72e3b0089531d67c2aca43326d320ac6ca

if [[ ! -d "$source_name" ]]; then
    curl --fail --location --retry 3 --proto '=https' --proto-redir '=https' -o "$archive" "$QEMU_SRC"
    printf '%s  %s\n' "$checksum" "$archive" | sha256sum -c -
    tar -xJf "$archive"
    patch -d "$source_name" -p1 < "$repo/scripts/android_home_capture.patch"
fi

build_qemu() (
    mode=$1
    shift
    mkdir -p "$mode"
    cd "$mode"
    "$work/$source_name/configure" --target-list=i386-softmmu \
        --disable-download --disable-docs --disable-werror --without-default-features \
        --enable-system --enable-pixman "$@"
    ninja -j "$(nproc)" qemu-system-i386
)

if [[ ! -x capture/qemu-system-i386 ]]; then
    build_qemu capture --enable-kvm --enable-tcg
fi
if [[ ! -x interpreter/qemu-system-i386 ]]; then
    build_qemu interpreter --disable-kvm --enable-tcg-interpreter
fi

python3 "$repo/scripts/prepare_android_home.py" \
    --capture-qemu "$work/capture/qemu-system-i386" \
    --interpreter-qemu "$work/interpreter/qemu-system-i386" \
    --firmware "$work/$source_name/pc-bios"
