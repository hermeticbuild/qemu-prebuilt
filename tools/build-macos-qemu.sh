#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "usage: tools/build-macos-qemu.sh [qemu-version] [target-list]" >&2
}

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "tools/build-macos-qemu.sh must run on a macOS host" >&2
    exit 1
fi

HOST_ARCH="$(uname -m)"
case "${HOST_ARCH}" in
    arm64)
        ARTIFACT_ARCH="arm64"
        ;;
    *)
        echo "unsupported macOS host architecture: ${HOST_ARCH}" >&2
        exit 1
        ;;
esac

QEMU_VERSION="${1:-${QEMU_VERSION:-11.0.0}}"
TARGET_LIST="${2:-${TARGET_LIST:-aarch64-softmmu,arm-softmmu}}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${OUT_DIR:-${ROOT_DIR}/out}"
WORK_DIR="${WORK_DIR:-${ROOT_DIR}/.macos-work}"

ARTIFACT_BASE_VERSION="${QEMU_VERSION#v}"
ARTIFACT_SERIAL="${ARTIFACT_SERIAL:-}"
ARTIFACT_VERSION="${ARTIFACT_BASE_VERSION}${ARTIFACT_SERIAL:+.${ARTIFACT_SERIAL}}"

QEMU_REPO="${QEMU_REPO:-https://gitlab.com/qemu-project/qemu.git}"
QEMU_REF="${QEMU_REF:-v${ARTIFACT_BASE_VERSION}}"
QEMU_BASENAME="qemu-${ARTIFACT_BASE_VERSION}"

for tool in make tar git pkg-config; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
        echo "missing required tool: ${tool}" >&2
        exit 1
    fi
done

if ! command -v meson >/dev/null 2>&1 && ! python3 -c 'import mesonbuild' >/dev/null 2>&1; then
    echo "missing meson; install it with: python3 -m pip install meson" >&2
    exit 1
fi

if ! command -v ninja >/dev/null 2>&1 && ! command -v samu >/dev/null 2>&1; then
    echo "missing ninja; install it with: python3 -m pip install ninja" >&2
    exit 1
fi

if ! pkg-config --exists glib-2.0; then
    echo "missing glib-2.0 development files; install them with: brew install glib" >&2
    exit 1
fi

if [[ ! -d "$(xcode-select -p 2>/dev/null || true)" ]]; then
    echo "missing Xcode command line tools; install them with: xcode-select --install" >&2
    exit 1
fi

mkdir -p "${OUT_DIR}" "${WORK_DIR}/src" "${WORK_DIR}/out" "${WORK_DIR}/dst"

if [[ ! -d "${WORK_DIR}/src/${QEMU_BASENAME}/.git" ]]; then
    git init "${WORK_DIR}/src/${QEMU_BASENAME}"
    git -C "${WORK_DIR}/src/${QEMU_BASENAME}" remote add origin "${QEMU_REPO}"
fi
git -C "${WORK_DIR}/src/${QEMU_BASENAME}" fetch --depth=1 origin "${QEMU_REF}"
git -C "${WORK_DIR}/src/${QEMU_BASENAME}" checkout --detach FETCH_HEAD

INSTALL_PREFIX="${WORK_DIR}/dst/qemu-macos-${ARTIFACT_ARCH}-${ARTIFACT_VERSION}"
rm -rf "${INSTALL_PREFIX}" "${WORK_DIR}/out/${QEMU_BASENAME}"
mkdir -p "${INSTALL_PREFIX}" "${WORK_DIR}/out/${QEMU_BASENAME}"

configure_args=(
    --prefix="${INSTALL_PREFIX}"
    --disable-debug-info
    --disable-werror
    --disable-docs
    --disable-gtk
    --disable-sdl
    --disable-vnc
    --disable-spice
    --disable-pa
    --disable-jack
    --disable-oss
    --disable-alsa
    --disable-brlapi
    --disable-dbus-display
    --disable-guest-agent
    --disable-pvg
    --enable-system
    --enable-tools
    --target-list="${TARGET_LIST}"
)

# clang resolves -fuse-ld=lld to the installed ld64.lld. Meson detects that as
# an Apple/LLD Mach-O linker and emits Mach-O link flags; without it, a bald ld
# (or any GNU-ld-compatible linker on PATH) makes Meson emit ELF-only flags
# such as --as-needed and --allow-shlib-undefined.
if clang -fuse-ld=lld -Wl,--version 2>/dev/null | grep -q 'LLD'; then
    configure_args+=(
        -Dc_link_args=-fuse-ld=lld
        -Dcpp_link_args=-fuse-ld=lld
        -Dobjc_link_args=-fuse-ld=lld
    )
fi

cd "${WORK_DIR}/out/${QEMU_BASENAME}"
"${WORK_DIR}/src/${QEMU_BASENAME}/configure" "${configure_args[@]}"
make "-j$(sysctl -n hw.ncpu)"
make "-j$(sysctl -n hw.ncpu)" install

for binary in qemu-system-aarch64 qemu-system-arm qemu-img; do
    if [[ ! -x "${INSTALL_PREFIX}/bin/${binary}" ]]; then
        echo "missing installed binary: ${INSTALL_PREFIX}/bin/${binary}" >&2
        exit 1
    fi
done
if [[ ! -d "${INSTALL_PREFIX}/share/qemu" ]]; then
    echo "missing installed QEMU data directory: ${INSTALL_PREFIX}/share/qemu" >&2
    exit 1
fi

"${ROOT_DIR}/tools/package-macos-qemu-artifacts.sh" \
    "${INSTALL_PREFIX}" \
    "${OUT_DIR}" \
    "${ARTIFACT_ARCH}" \
    "${ARTIFACT_VERSION}"

# Smoke test the binaries straight from the installed prefix.
"${INSTALL_PREFIX}/bin/qemu-img" --version >/dev/null
"${INSTALL_PREFIX}/bin/qemu-system-aarch64" --version >/dev/null
"${INSTALL_PREFIX}/bin/qemu-system-arm" --version >/dev/null

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "attestation_name=qemu-macos-${ARTIFACT_ARCH}-${ARTIFACT_VERSION}.attestation.jsonl" >> "${GITHUB_OUTPUT}"
fi
