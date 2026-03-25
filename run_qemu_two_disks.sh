#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

ARCH="${ARCH:-riscv}"
SMP="${SMP:-2}"
MEM="${MEM:-2048}"
ROOT_DEV="${ROOT_DEV:-/dev/vda}"
INIT_OVERRIDE="${INIT_OVERRIDE:-auto}" # auto|none|/path/to/init

# Primary disk: system/root disk produced by build_kernel_and_disk.sh
# Secondary disk: test/data disk (LTP image preferred if available)
RISCV_LTP_DISK_DEFAULT="/mnt/data/os_competition/images/sdcard-rv.img"
LOONGARCH_LTP_DISK_DEFAULT="/mnt/data/os_competition/images/sdcard-la.img"
LOONGARCH_QEMU_DEFAULT="/mnt/data/os_competition/qemu-11.0.0-rc1/build/qemu-system-loongarch64"
LOONGARCH_BIOS_DEFAULT="/mnt/data/os_competition/qemu-11.0.0-rc1/build/pc-bios/edk2-loongarch64-code.fd"
LOONGARCH_BIOS="${LOONGARCH_BIOS:-${LOONGARCH_BIOS_DEFAULT}}"
#没有传入就去下载
LOONGARCH_BIOS_URL_DEFAULT="https://www.anheng.com/loongson/firmware/LoongArchVirtMachine/QEMU_EFI.fd"
AUTO_FETCH_LOONGARCH_BIOS="${AUTO_FETCH_LOONGARCH_BIOS:-1}"

usage() {
  cat <<USAGE
Usage:
  $0 [--arch riscv|loongarch] [--smp N] [--mem MB] [--root-dev /dev/vda|/dev/vda1] [--init PATH|none|auto]

Options:
  --arch        Target arch, default: riscv
  --smp         vCPU count, default: 2
  --mem         Memory in MB, default: 2048
  --root-dev    Linux root device, default: /dev/vda
  --init        Kernel init override, default: auto
  -h, --help    Show this help

Env overrides:
  RISCV_SYS_DISK, LOONGARCH_SYS_DISK
  RISCV_TEST_DISK, LOONGARCH_TEST_DISK
  RISCV_LTP_DISK, LOONGARCH_LTP_DISK
  QEMU_RISCV, QEMU_LOONGARCH
  INIT_OVERRIDE=auto|none|/path/to/init
  LOONGARCH_BIOS=/path/to/firmware.fd
  AUTO_FETCH_LOONGARCH_BIOS=1|0

Loongarch defaults (no env needed):
  QEMU : /mnt/data/os_competition/qemu-11.0.0-rc1/build/qemu-system-loongarch64
  BIOS : /mnt/data/os_competition/qemu-11.0.0-rc1/build/pc-bios/edk2-loongarch64-code.fd
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      ARCH="$2"; shift 2 ;;
    --smp)
      SMP="$2"; shift 2 ;;
    --mem)
      MEM="$2"; shift 2 ;;
    --root-dev)
      ROOT_DEV="$2"; shift 2 ;;
    --init)
      INIT_OVERRIDE="$2"; shift 2 ;;
    *=*)
      # Accept shell-like VAR=value style, e.g. ./run_qemu_two_disks.sh ARCH=loongarch
      key="${1%%=*}"
      val="${1#*=}"
      case "${key}" in
        ARCH) ARCH="${val}" ;;
        SMP) SMP="${val}" ;;
        MEM) MEM="${val}" ;;
        ROOT_DEV) ROOT_DEV="${val}" ;;
        INIT_OVERRIDE) INIT_OVERRIDE="${val}" ;;
        LOONGARCH_BIOS) LOONGARCH_BIOS="${val}" ;;
        AUTO_FETCH_LOONGARCH_BIOS) AUTO_FETCH_LOONGARCH_BIOS="${val}" ;;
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

if [[ "${AUTO_FETCH_LOONGARCH_BIOS}" != "0" && "${AUTO_FETCH_LOONGARCH_BIOS}" != "1" ]]; then
  echo "Invalid AUTO_FETCH_LOONGARCH_BIOS: ${AUTO_FETCH_LOONGARCH_BIOS} (must be 0 or 1)" >&2
  exit 1
fi

if [[ "${ARCH}" != "riscv" && "${ARCH}" != "loongarch" ]]; then
  echo "Invalid --arch: ${ARCH} (must be riscv or loongarch)" >&2
  exit 1
fi

ensure_fallback_disk() {
  local disk="$1"
  if [[ -f "${disk}" ]]; then
    return 0
  fi
  mkdir -p "$(dirname "${disk}")"
  truncate -s 512M "${disk}"
  mkfs.ext4 -F -L data "${disk}" >/dev/null
}

disk_has_file() {
  local disk="$1"
  local path="$2"
  local out
  if ! command -v debugfs >/dev/null 2>&1; then
    return 1
  fi
  out="$(debugfs -R "stat ${path}" "${disk}" 2>&1 || true)"
  [[ "${out}" == *"Inode:"* ]]
}

prepare_loongarch_bios_if_needed() {
  if [[ -n "${LOONGARCH_BIOS}" && -f "${LOONGARCH_BIOS}" ]]; then
    return 0
  fi
  if [[ -n "${LOONGARCH_BIOS}" && ! -f "${LOONGARCH_BIOS}" ]]; then
    echo "Warning: LOONGARCH_BIOS not found at default path: ${LOONGARCH_BIOS}" >&2
    echo "         fallback to auto-downloaded firmware cache." >&2
  fi
  if [[ "${AUTO_FETCH_LOONGARCH_BIOS}" != "1" ]]; then
    return 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  mkdir -p images/firmware
  LOONGARCH_BIOS="images/firmware/QEMU_EFI-loongarch64.fd"
  if [[ ! -f "${LOONGARCH_BIOS}" ]]; then
    echo "Downloading loongarch firmware: ${LOONGARCH_BIOS_URL_DEFAULT}"
    if ! curl -fL --retry 5 --retry-all-errors -o "${LOONGARCH_BIOS}" "${LOONGARCH_BIOS_URL_DEFAULT}"; then
      rm -f "${LOONGARCH_BIOS}"
      return 1
    fi
  fi
  return 0
}

if [[ "${ARCH}" == "riscv" ]]; then
  QEMU_BIN="${QEMU_RISCV:-qemu-system-riscv64}"
  KERNEL_IMAGE="out-simple/riscv/arch/riscv/boot/Image"
  PRIMARY_DISK="${RISCV_SYS_DISK:-images/riscv-system.img}"
  SECONDARY_DISK="${RISCV_TEST_DISK:-${RISCV_LTP_DISK:-${RISCV_LTP_DISK_DEFAULT}}}"
  if [[ -z "${SECONDARY_DISK}" ]]; then
    SECONDARY_DISK="images/riscv-data.img"
  fi
else
  if [[ -n "${QEMU_LOONGARCH:-}" ]]; then
    QEMU_BIN="${QEMU_LOONGARCH}"
  elif [[ -x "${LOONGARCH_QEMU_DEFAULT}" ]]; then
    QEMU_BIN="${LOONGARCH_QEMU_DEFAULT}"
  else
    QEMU_BIN="qemu-system-loongarch64"
  fi
  # qemu-system-loongarch64 -kernel expects an ELF image.
  if [[ -f "out-simple/loongarch/vmlinux" ]]; then
    KERNEL_IMAGE="out-simple/loongarch/vmlinux"
  else
    KERNEL_IMAGE="out-simple/loongarch/arch/loongarch/boot/vmlinuz.efi"
  fi
  PRIMARY_DISK="${LOONGARCH_SYS_DISK:-images/loongarch-system.img}"
  SECONDARY_DISK="${LOONGARCH_TEST_DISK:-${LOONGARCH_LTP_DISK:-${LOONGARCH_LTP_DISK_DEFAULT}}}"
  if [[ -z "${SECONDARY_DISK}" ]]; then
    SECONDARY_DISK="images/loongarch-data.img"
  fi
fi

# Check previous script output
if [[ ! -f "${KERNEL_IMAGE}" ]]; then
  echo "Kernel image not found: ${KERNEL_IMAGE}" >&2
  echo "Run ./build_kernel_and_disk.sh --arch ${ARCH} first." >&2
  exit 1
fi
if [[ ! -f "${PRIMARY_DISK}" ]]; then
  echo "System disk not found: ${PRIMARY_DISK}" >&2
  echo "Run ./build_kernel_and_disk.sh --arch ${ARCH} first." >&2
  exit 1
fi

if ! command -v "${QEMU_BIN}" >/dev/null 2>&1; then
  echo "QEMU binary not found: ${QEMU_BIN}" >&2
  exit 1
fi

# Always attach two disks.
if [[ ! -f "${SECONDARY_DISK}" ]]; then
  ensure_fallback_disk "${SECONDARY_DISK}"
fi

echo "Booting ${ARCH} with two disks:"
echo "  kernel: ${KERNEL_IMAGE}"
echo "  disk0 : ${PRIMARY_DISK}"
echo "  disk1 : ${SECONDARY_DISK}"

KERNEL_APPEND="root=${ROOT_DEV} rw console=ttyS0"
if [[ "${INIT_OVERRIDE}" == "auto" ]]; then
  # Alpine minirootfs uses busybox init but may not include openrc.
  # If /sbin/openrc is missing while /bin/sh exists, force init=/bin/sh.
  if ! disk_has_file "${PRIMARY_DISK}" "/sbin/openrc" && disk_has_file "${PRIMARY_DISK}" "/bin/sh"; then
    KERNEL_APPEND="${KERNEL_APPEND} init=/bin/sh"
    echo "  init  : auto -> /bin/sh (no /sbin/openrc in rootfs)"
  fi
elif [[ "${INIT_OVERRIDE}" != "none" ]]; then
  KERNEL_APPEND="${KERNEL_APPEND} init=${INIT_OVERRIDE}"
  echo "  init  : ${INIT_OVERRIDE}"
fi

if [[ "${ARCH}" == "loongarch" ]]; then
  prepare_loongarch_bios_if_needed || true
  if [[ -n "${LOONGARCH_BIOS}" ]]; then
    if [[ ! -f "${LOONGARCH_BIOS}" ]]; then
      echo "LOONGARCH_BIOS not found: ${LOONGARCH_BIOS}" >&2
      exit 1
    fi
    echo "  bios  : ${LOONGARCH_BIOS}"
  else
    # On many QEMU 8.2 setups, loongarch may hang silently with -kernel and no firmware.
    echo "Warning: LOONGARCH_BIOS is not set." >&2
    echo "If loongarch boots with no output, install/provide firmware and run:" >&2
    echo "  LOONGARCH_BIOS=/path/to/firmware.fd ./run_qemu_two_disks.sh ARCH=loongarch" >&2
  fi
fi

if [[ "${ARCH}" == "riscv" ]]; then
  exec "${QEMU_BIN}" \
    -machine virt -cpu rv64 -smp "${SMP}" -m "${MEM}" \
    -nographic \
    -kernel "${KERNEL_IMAGE}" \
    -append "${KERNEL_APPEND}" \
    -drive file="${PRIMARY_DISK}",if=none,format=raw,id=vdisk0 \
    -device virtio-blk-device,drive=vdisk0 \
    -drive file="${SECONDARY_DISK}",if=none,format=raw,id=vdisk1 \
    -device virtio-blk-device,drive=vdisk1
else
  if [[ -n "${LOONGARCH_BIOS}" ]]; then
    ESP_DIR="images/loongarch-esp"
    EFI_BOOT_IMAGE="out-simple/loongarch/arch/loongarch/boot/vmlinuz.efi"
    if [[ ! -f "${EFI_BOOT_IMAGE}" ]]; then
      echo "Missing EFI kernel image for loongarch: ${EFI_BOOT_IMAGE}" >&2
      echo "Run ./build_kernel_and_disk.sh --arch loongarch first." >&2
      exit 1
    fi

    EFI_KERNEL_APPEND="${KERNEL_APPEND}"
    if [[ "${ROOT_DEV}" == "/dev/vda" ]]; then
      EFI_KERNEL_APPEND="${EFI_KERNEL_APPEND/root=\/dev\/vda/root=\/dev\/vdb}"
      echo "  root  : /dev/vdb (UEFI mode: fs0/ESP occupies vda)"
    else
      echo "  root  : ${ROOT_DEV} (user override)"
    fi

    rm -rf "${ESP_DIR}"
    mkdir -p "${ESP_DIR}/EFI/BOOT"
    cp -f "${EFI_BOOT_IMAGE}" "${ESP_DIR}/EFI/BOOT/BOOTLOONGARCH64.EFI"
    printf 'fs0:\\EFI\\BOOT\\BOOTLOONGARCH64.EFI %s\n' "${EFI_KERNEL_APPEND}" > "${ESP_DIR}/startup.nsh"
    echo "  esp   : ${ESP_DIR} (startup.nsh -> BOOTLOONGARCH64.EFI)"

    exec "${QEMU_BIN}" \
      -machine virt -smp "${SMP}" -m "${MEM}" \
      -nographic \
      -bios "${LOONGARCH_BIOS}" \
      -drive file=fat:rw:${ESP_DIR},if=virtio,format=raw \
      -drive file="${PRIMARY_DISK}",if=virtio,format=raw \
      -drive file="${SECONDARY_DISK}",if=virtio,format=raw
  else
    # Fallback direct kernel boot (may hang on some QEMU versions).
    exec "${QEMU_BIN}" \
      -machine virt -smp "${SMP}" -m "${MEM}" \
      -nographic \
      -kernel "${KERNEL_IMAGE}" \
      -append "${KERNEL_APPEND}" \
      -drive file="${PRIMARY_DISK}",if=virtio,format=raw \
      -drive file="${SECONDARY_DISK}",if=virtio,format=raw
  fi
fi
