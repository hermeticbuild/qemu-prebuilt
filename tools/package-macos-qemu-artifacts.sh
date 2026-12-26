#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "usage: tools/package-macos-qemu-artifacts.sh <install-dir> <out-dir> <arch> <artifact-version>" >&2
}

INSTALL_DIR="${1:-}"
OUT_DIR="${2:-}"
ARTIFACT_ARCH="${3:-}"
ARTIFACT_VERSION="${4:-}"

if [[ -z "${INSTALL_DIR}" || -z "${OUT_DIR}" || -z "${ARTIFACT_ARCH}" || -z "${ARTIFACT_VERSION}" ]]; then
    usage
    exit 1
fi

BIN_DIR="${INSTALL_DIR}/bin"
DATA_DIR="${INSTALL_DIR}/share/qemu"
TAR="${TAR:-tar}"
HOST_OS="macos"

mkdir -p "${OUT_DIR}"

make_archive() {
    local artifact_basename="${1:?artifact basename}"
    local staging_dir="${2:?staging dir}"

    local tar_gz="${OUT_DIR}/${artifact_basename}.tar.gz"
    local tar_zst="${OUT_DIR}/${artifact_basename}.tar.zst"

    "${TAR}" -czf "${tar_gz}" -C "${staging_dir}" .
    "${TAR}" --zstd -cf "${tar_zst}" -C "${staging_dir}" .

    gzip -t "${tar_gz}"
    zstd -q -t "${tar_zst}"
}

package_img() {
    local staging_dir
    staging_dir="$(mktemp -d)"
    mkdir -p "${staging_dir}/bin"
    cp "${BIN_DIR}/qemu-img" "${staging_dir}/bin/qemu-img"
    chmod 0755 "${staging_dir}/bin/qemu-img"
    make_archive "qemu-img-${HOST_OS}-${ARTIFACT_ARCH}-${ARTIFACT_VERSION}" "${staging_dir}"
    rm -rf "${staging_dir}"
}

package_system() {
    if [[ ! -d "${BIN_DIR}" ]]; then
        echo "missing QEMU bin directory: ${BIN_DIR}" >&2
        exit 1
    fi

    local artifact_count=0
    for qemu_binary in "${BIN_DIR}"/qemu-system-*; do
        if [[ ! -f "${qemu_binary}" ]]; then
            continue
        fi

        local binary_name system_target artifact_basename staging_dir
        binary_name="$(basename "${qemu_binary}")"
        system_target="${binary_name#qemu-system-}-softmmu"
        artifact_basename="qemu-system-bin-${HOST_OS}-${ARTIFACT_ARCH}-${system_target}-${ARTIFACT_VERSION}"
        staging_dir="$(mktemp -d)"
        mkdir -p "${staging_dir}/bin"
        cp "${qemu_binary}" "${staging_dir}/bin/${binary_name}"
        chmod 0755 "${staging_dir}/bin/${binary_name}"
        make_archive "${artifact_basename}" "${staging_dir}"
        rm -rf "${staging_dir}"
        artifact_count="$((artifact_count + 1))"
    done

    if (( artifact_count == 0 )); then
        echo "no qemu-system-* binaries found in ${BIN_DIR}" >&2
        exit 1
    fi
}

package_system_data() {
    if [[ ! -d "${DATA_DIR}" ]]; then
        echo "missing QEMU system data directory: ${DATA_DIR}" >&2
        exit 1
    fi

    local artifact_basename="qemu-system-data-${HOST_OS}-${ARTIFACT_ARCH}-${ARTIFACT_VERSION}"
    local staging_dir
    staging_dir="$(mktemp -d)"
    mkdir -p "${staging_dir}/share"
    cp -a "${DATA_DIR}" "${staging_dir}/share/qemu"
    make_archive "${artifact_basename}" "${staging_dir}"
    rm -rf "${staging_dir}"
}

package_img
package_system
package_system_data
