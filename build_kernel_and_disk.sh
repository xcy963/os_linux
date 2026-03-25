#!/usr/bin/env bash
set -euo pipefail

# RISCV_ROOTFS_DIR=images/rootfs-riscv64-alpine ./build_kernel_and_disk.sh --arch riscv --disk-mode rootfs
# LOONGARCH_ROOTFS_DIR=images/rootfs-loongarch64-alpine ./build_kernel_and_disk.sh --arch loongarch --disk-mode rootfs


SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

ARCH="${ARCH:-riscv}"
DISK_MODE="${DISK_MODE:-auto}"   # auto|min|rootfs|ltp
JOBS="${JOBS:-$(nproc)}"
REQUIRE_BOOTABLE_SYS_DISK="${REQUIRE_BOOTABLE_SYS_DISK:-1}"
GENERATE_COMPILE_COMMANDS="${GENERATE_COMPILE_COMMANDS:-1}"
AUTO_FETCH_ROOTFS="${AUTO_FETCH_ROOTFS:-1}"

RISCV_LTP_DISK_DEFAULT="/mnt/data/os_competition/image/sdcard-rv.img"
LOONGARCH_LTP_DISK_DEFAULT="/mnt/data/os_competition/images/sdcard-la.img"

usage() {
  cat <<USAGE
Usage:
  $0 [--arch riscv|loongarch] [--disk-mode auto|min|rootfs|ltp] [--jobs N]

Options:
  --arch        Target arch, default: riscv
  --disk-mode   auto|min|rootfs|ltp, default: auto
  --jobs        Build jobs, default: nproc
  -h, --help    Show this help

Env overrides:
  RISCV_ROOTFS_DIR, LOONGARCH_ROOTFS_DIR
  RISCV_LTP_DISK, LOONGARCH_LTP_DISK
  RISCV_SYS_DISK, LOONGARCH_SYS_DISK
  RISCV_CROSS, LOONGARCH_CROSS
  REQUIRE_BOOTABLE_SYS_DISK=1|0  (default: 1)
  GENERATE_COMPILE_COMMANDS=1|0  (default: 1)
  AUTO_FETCH_ROOTFS=1|0          (default: 1)

Examples:
  $0
  $0 --arch riscv --disk-mode ltp
  RISCV_ROOTFS_DIR=/path/to/rootfs $0 --arch riscv --disk-mode rootfs
  $0 --arch loongarch --disk-mode min
USAGE
}

#解析命令参数
while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      ARCH="$2"; shift 2 ;;
    --disk-mode)
      DISK_MODE="$2"; shift 2 ;;
    --jobs)
      JOBS="$2"; shift 2 ;;
    *=*)
      key="${1%%=*}"
      val="${1#*=}"
      case "${key}" in
        ARCH) ARCH="${val}" ;;
        DISK_MODE) DISK_MODE="${val}" ;;
        JOBS) JOBS="${val}" ;;
        REQUIRE_BOOTABLE_SYS_DISK) REQUIRE_BOOTABLE_SYS_DISK="${val}" ;;
        GENERATE_COMPILE_COMMANDS) GENERATE_COMPILE_COMMANDS="${val}" ;;
        AUTO_FETCH_ROOTFS) AUTO_FETCH_ROOTFS="${val}" ;;
        RISCV_ROOTFS_DIR) RISCV_ROOTFS_DIR="${val}" ;;
        LOONGARCH_ROOTFS_DIR) LOONGARCH_ROOTFS_DIR="${val}" ;;
        RISCV_LTP_DISK) RISCV_LTP_DISK="${val}" ;;
        LOONGARCH_LTP_DISK) LOONGARCH_LTP_DISK="${val}" ;;
        RISCV_SYS_DISK) RISCV_SYS_DISK="${val}" ;;
        LOONGARCH_SYS_DISK) LOONGARCH_SYS_DISK="${val}" ;;
        RISCV_CROSS) RISCV_CROSS="${val}" ;;
        LOONGARCH_CROSS) LOONGARCH_CROSS="${val}" ;;
        *)
          echo "Unknown assignment argument: $1" >&2
          usage
          exit 1 ;;
      esac
      shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1 ;;
  esac
done

if [[ "${ARCH}" != "riscv" && "${ARCH}" != "loongarch" ]]; then
  echo "Invalid --arch: ${ARCH} (must be riscv or loongarch)" >&2
  exit 1
fi

if [[ "${DISK_MODE}" != "auto" && "${DISK_MODE}" != "min" && "${DISK_MODE}" != "rootfs" && "${DISK_MODE}" != "ltp" ]]; then
  echo "Invalid --disk-mode: ${DISK_MODE} (must be auto|min|rootfs|ltp)" >&2
  exit 1
fi

if ! command -v make >/dev/null 2>&1; then
  echo "make not found" >&2
  exit 1
fi
if ! command -v mkfs.ext4 >/dev/null 2>&1; then
  echo "mkfs.ext4 not found (install e2fsprogs)" >&2
  exit 1
fi

if [[ "${REQUIRE_BOOTABLE_SYS_DISK}" != "0" && "${REQUIRE_BOOTABLE_SYS_DISK}" != "1" ]]; then
  echo "Invalid REQUIRE_BOOTABLE_SYS_DISK: ${REQUIRE_BOOTABLE_SYS_DISK} (must be 0 or 1)" >&2
  exit 1
fi
if [[ "${GENERATE_COMPILE_COMMANDS}" != "0" && "${GENERATE_COMPILE_COMMANDS}" != "1" ]]; then
  echo "Invalid GENERATE_COMPILE_COMMANDS: ${GENERATE_COMPILE_COMMANDS} (must be 0 or 1)" >&2
  exit 1
fi
if [[ "${AUTO_FETCH_ROOTFS}" != "0" && "${AUTO_FETCH_ROOTFS}" != "1" ]]; then
  echo "Invalid AUTO_FETCH_ROOTFS: ${AUTO_FETCH_ROOTFS} (must be 0 or 1)" >&2
  exit 1
fi

check_cross_toolchain() {
  local arch="$1"
  local cross="$2"
  local cc="${cross}gcc"
  if command -v "${cc}" >/dev/null 2>&1; then
    CC_OVERRIDE=""
    return 0
  fi

  # Ubuntu loongarch toolchain may provide gcc-13 without gcc symlink.
  if [[ "${arch}" == "loongarch" ]] && command -v "${cross}gcc-13" >/dev/null 2>&1; then
    CC_OVERRIDE="${cross}gcc-13"
    echo "Info: ${cc} not found, fallback to ${CC_OVERRIDE}" >&2
    return 0
  fi

  echo "Cross compiler not found: ${cc}" >&2
  echo "On Ubuntu, install toolchains with:" >&2
  echo "  sudo apt update" >&2
  if [[ "${arch}" == "riscv" ]]; then
    echo "  sudo apt install -y gcc-riscv64-linux-gnu binutils-riscv64-linux-gnu" >&2
  else
    echo "  sudo apt install -y gcc-13-loongarch64-linux-gnu binutils-loongarch64-linux-gnu" >&2
  fi
  echo "Or override prefix manually, e.g.:" >&2
  if [[ "${arch}" == "riscv" ]]; then
    echo "  RISCV_CROSS=<your-prefix-> ./build_kernel_and_disk.sh --arch riscv" >&2
  else
    echo "  LOONGARCH_CROSS=<your-prefix-> ./build_kernel_and_disk.sh --arch loongarch" >&2
  fi
  exit 1
}

if [[ "${ARCH}" == "riscv" ]]; then
  CROSS_PREFIX="${RISCV_CROSS:-riscv64-linux-gnu-}"
  SYS_DISK="${RISCV_SYS_DISK:-images/riscv-system.img}"
  LTP_DISK="${RISCV_LTP_DISK:-${RISCV_LTP_DISK_DEFAULT}}"
  ROOTFS_DIR="${RISCV_ROOTFS_DIR:-images/rootfs-riscv64-alpine}"
  ROOTFS_ARCH_TAG="riscv64"
  TARGET_BUILD="build-riscv"
  TARGET_DISK_MIN="sysdisk-riscv-min"
  TARGET_DISK_ROOTFS="sysdisk-riscv-rootfs"
  TARGET_DISK_LTP="sysdisk-riscv-ltp"
  KERNEL_IMAGE="out-simple/riscv/arch/riscv/boot/Image"
  BUILD_OUT_DIR="out-simple/riscv"
else
  CROSS_PREFIX="${LOONGARCH_CROSS:-loongarch64-linux-gnu-}"
  SYS_DISK="${LOONGARCH_SYS_DISK:-images/loongarch-system.img}"
  LTP_DISK="${LOONGARCH_LTP_DISK:-${LOONGARCH_LTP_DISK_DEFAULT}}"
  ROOTFS_DIR="${LOONGARCH_ROOTFS_DIR:-images/rootfs-loongarch64-alpine}"
  ROOTFS_ARCH_TAG="loongarch64"
  TARGET_BUILD="build-loongarch"
  TARGET_DISK_MIN="sysdisk-loongarch-min"
  TARGET_DISK_ROOTFS="sysdisk-loongarch-rootfs"
  TARGET_DISK_LTP="sysdisk-loongarch-ltp"
  KERNEL_IMAGE="out-simple/loongarch/arch/loongarch/boot/vmlinuz.efi"
  BUILD_OUT_DIR="out-simple/loongarch"
fi

check_cross_toolchain "${ARCH}" "${CROSS_PREFIX}"
MAKE_CC_OVERRIDE_ARGS=()
if [[ -n "${CC_OVERRIDE:-}" ]]; then
  MAKE_CC_OVERRIDE_ARGS+=(CC="${CC_OVERRIDE}")
fi

download_default_rootfs_if_needed() {
  local rootfs_dir="$1"
  local arch_tag="$2"
  local force="${3:-0}"
  local base_url file tarball

  if [[ "${force}" != "1" && -d "${rootfs_dir}" ]]; then
    return 0
  fi
  if [[ "${AUTO_FETCH_ROOTFS}" != "1" ]]; then
    return 1
  fi

  if ! command -v curl >/dev/null 2>&1; then
    echo "curl not found, cannot auto download rootfs (install curl or set ROOTFS_DIR manually)" >&2
    return 1
  fi
  if ! command -v tar >/dev/null 2>&1; then
    echo "tar not found, cannot auto extract rootfs (install tar or set ROOTFS_DIR manually)" >&2
    return 1
  fi

  base_url="https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/${arch_tag}"
  file="$(
    curl -fLsS --retry 3 --retry-all-errors "${base_url}/" \
      | rg -o "alpine-minirootfs-[^\" ]*-${arch_tag}.tar.gz" \
      | sort -V | tail -n 1 || true
  )"
  if [[ -z "${file}" ]]; then
    echo "Failed to query Alpine minirootfs for ${arch_tag} from: ${base_url}/" >&2
    return 1
  fi

  mkdir -p images
  tarball="images/${file}"
  echo "Auto downloading rootfs: ${base_url}/${file}"
  if ! curl -fL --retry 5 --retry-all-errors -o "${tarball}" "${base_url}/${file}"; then
    echo "Failed to download rootfs tarball: ${base_url}/${file}" >&2
    return 1
  fi

  rm -rf "${rootfs_dir}"
  mkdir -p "${rootfs_dir}"
  if ! tar -xzf "${tarball}" -C "${rootfs_dir}"; then
    echo "Failed to extract rootfs tarball: ${tarball}" >&2
    return 1
  fi

  if [[ ! -e "${rootfs_dir}/sbin/init" && ! -e "${rootfs_dir}/bin/sh" ]]; then
    echo "Downloaded rootfs looks invalid (missing /sbin/init and /bin/sh): ${rootfs_dir}" >&2
    return 1
  fi
  echo "Rootfs prepared at: ${rootfs_dir}"
  return 0
}

no_bootable_source_hint() {
  cat >&2 <<HINT
DISK_MODE=auto needs a bootable source disk/rootfs but none was found.
Provide one of:
  1) RISCV_ROOTFS_DIR/LOONGARCH_ROOTFS_DIR + --disk-mode rootfs
  2) RISCV_LTP_DISK/LOONGARCH_LTP_DISK + --disk-mode ltp
If you intentionally want an empty ext4 image, use:
  --disk-mode min
Or disable this check:
  REQUIRE_BOOTABLE_SYS_DISK=0
HINT
}

rootfs_dir_has_init_candidate() {
  local dir="$1"
  local p
  for p in /sbin/init /etc/init /bin/init /bin/sh /init; do
    if [[ -e "${dir}${p}" ]]; then
      return 0
    fi
  done
  return 1
}

disk_image_has_init_candidate() {
  local disk="$1"
  local out
  local p

  if ! command -v debugfs >/dev/null 2>&1; then
    echo "debugfs not found, skip bootability check for ${disk}" >&2
    return 0
  fi

  for p in /sbin/init /etc/init /bin/init /bin/sh /init; do
    out="$(debugfs -R "stat ${p}" "${disk}" 2>&1 || true)"
    if [[ "${out}" == *"Inode:"* ]]; then
      return 0
    fi
  done
  return 1
}

select_disk_target() {
  case "${DISK_MODE}" in
    min)
      echo "${TARGET_DISK_MIN}" ;;
    rootfs)
      echo "${TARGET_DISK_ROOTFS}" ;;
    ltp)
      echo "${TARGET_DISK_LTP}" ;;
    auto)
      if [[ -n "${ROOTFS_DIR}" && -d "${ROOTFS_DIR}" ]]; then
        echo "${TARGET_DISK_ROOTFS}"
      elif [[ "${AUTO_FETCH_ROOTFS}" == "1" && -n "${ROOTFS_DIR}" ]]; then
        echo "${TARGET_DISK_ROOTFS}"
      elif [[ -n "${LTP_DISK}" && -f "${LTP_DISK}" ]]; then
        echo "${TARGET_DISK_LTP}"
      else
        if [[ "${REQUIRE_BOOTABLE_SYS_DISK}" == "1" ]]; then
          echo "AUTO_NO_BOOTABLE_SOURCE"
        else
          echo "${TARGET_DISK_MIN}"
        fi
      fi
      ;;
  esac
}

DISK_TARGET="$(select_disk_target)"
if [[ "${DISK_TARGET}" == "AUTO_NO_BOOTABLE_SOURCE" ]]; then
  no_bootable_source_hint
  exit 1
fi

echo "[1/2] Build system disk image"
if [[ "${DISK_TARGET}" == "${TARGET_DISK_ROOTFS}" ]]; then
  if [[ -z "${ROOTFS_DIR}" || ! -d "${ROOTFS_DIR}" ]]; then
    if ! download_default_rootfs_if_needed "${ROOTFS_DIR}" "${ROOTFS_ARCH_TAG}"; then
      echo "DISK_MODE=rootfs requires existing ROOTFS_DIR" >&2
      exit 1
    fi
  fi
  if [[ "${REQUIRE_BOOTABLE_SYS_DISK}" == "1" ]] && ! rootfs_dir_has_init_candidate "${ROOTFS_DIR}"; then
    if [[ "${AUTO_FETCH_ROOTFS}" == "1" ]]; then
      echo "ROOTFS_DIR looks invalid, re-downloading default rootfs: ${ROOTFS_DIR}" >&2
      if ! download_default_rootfs_if_needed "${ROOTFS_DIR}" "${ROOTFS_ARCH_TAG}" 1; then
        echo "ROOTFS_DIR does not contain init candidate (/sbin/init,/etc/init,/bin/init,/bin/sh,/init): ${ROOTFS_DIR}" >&2
        exit 1
      fi
    fi
  fi
  if [[ "${REQUIRE_BOOTABLE_SYS_DISK}" == "1" ]] && ! rootfs_dir_has_init_candidate "${ROOTFS_DIR}"; then
    echo "ROOTFS_DIR does not contain init candidate (/sbin/init,/etc/init,/bin/init,/bin/sh,/init): ${ROOTFS_DIR}" >&2
    exit 1
  fi
fi
if [[ "${DISK_TARGET}" == "${TARGET_DISK_LTP}" ]]; then
  if [[ -z "${LTP_DISK}" || ! -f "${LTP_DISK}" ]]; then
    echo "DISK_MODE=ltp requires existing LTP_DISK" >&2
    exit 1
  fi
fi

make -f Makefile.simple "${DISK_TARGET}" \
  JOBS="${JOBS}" \
  RISCV_ROOTFS_DIR="$([[ "${ARCH}" == "riscv" ]] && echo "${ROOTFS_DIR}" || echo "${RISCV_ROOTFS_DIR:-}")" \
  LOONGARCH_ROOTFS_DIR="$([[ "${ARCH}" == "loongarch" ]] && echo "${ROOTFS_DIR}" || echo "${LOONGARCH_ROOTFS_DIR:-}")" \
  RISCV_LTP_DISK="${RISCV_LTP_DISK:-${RISCV_LTP_DISK_DEFAULT}}" \
  LOONGARCH_LTP_DISK="${LOONGARCH_LTP_DISK:-${LOONGARCH_LTP_DISK_DEFAULT}}" \
  RISCV_SYS_DISK="${RISCV_SYS_DISK:-images/riscv-system.img}" \
  LOONGARCH_SYS_DISK="${LOONGARCH_SYS_DISK:-images/loongarch-system.img}"

if [[ "${REQUIRE_BOOTABLE_SYS_DISK}" == "1" && "${DISK_TARGET}" != "${TARGET_DISK_MIN}" ]]; then
  if ! disk_image_has_init_candidate "${SYS_DISK}"; then
    echo "System disk appears non-bootable (no init candidate found in image): ${SYS_DISK}" >&2
    echo "Use a full rootfs/LTP disk, or set REQUIRE_BOOTABLE_SYS_DISK=0 to bypass this check." >&2
    exit 1
  fi
fi

echo "[2/2] Build kernel (${ARCH})"
make -f Makefile.simple "${TARGET_BUILD}" \
  JOBS="${JOBS}" \
  RISCV_CROSS="${RISCV_CROSS:-riscv64-linux-gnu-}" \
  LOONGARCH_CROSS="${LOONGARCH_CROSS:-loongarch64-linux-gnu-}" \
  "${MAKE_CC_OVERRIDE_ARGS[@]}"

if [[ ! -f "${KERNEL_IMAGE}" ]]; then
  echo "Kernel image not found after build: ${KERNEL_IMAGE}" >&2
  exit 1
fi
if [[ ! -f "${SYS_DISK}" ]]; then
  echo "System disk not found after build: ${SYS_DISK}" >&2
  exit 1
fi

COMPILE_COMMANDS_FILE="compile_commands.${ARCH}.json"
if [[ "${GENERATE_COMPILE_COMMANDS}" == "1" ]]; then
  if command -v python3 >/dev/null 2>&1; then
    echo "[extra] Generate ${COMPILE_COMMANDS_FILE}"
    if python3 scripts/clang-tools/gen_compile_commands.py -d "${BUILD_OUT_DIR}" -o "${COMPILE_COMMANDS_FILE}"; then
      cp -f "${COMPILE_COMMANDS_FILE}" compile_commands.json
    else
      echo "Warning: failed to generate ${COMPILE_COMMANDS_FILE}" >&2
    fi
  else
    echo "Warning: python3 not found, skip compile_commands generation" >&2
  fi
fi

echo "Done."
echo "  ARCH        : ${ARCH}"
echo "  Kernel image: ${KERNEL_IMAGE}"
echo "  System disk : ${SYS_DISK}"
if [[ "${GENERATE_COMPILE_COMMANDS}" == "1" ]]; then
  if [[ -f "${COMPILE_COMMANDS_FILE}" ]]; then
    echo "  CompDB arch : ${COMPILE_COMMANDS_FILE}"
    echo "  CompDB link : compile_commands.json"
  fi
fi
