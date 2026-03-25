#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

DRY_RUN=0
QUIET=0

usage() {
  cat <<USAGE
Usage:
  $0 [--dry-run] [--quiet]

Options:
  --dry-run   Show what would be removed, without deleting anything
  --quiet     Reduce log output
  -h, --help  Show this help

What it cleans:
  - make -f Makefile.simple distclean  (removes out-simple/ and images/)
  - compile_commands.json
  - compile_commands.riscv.json
  - compile_commands.loongarch.json
USAGE
}

log() {
  if [[ "${QUIET}" == "0" ]]; then
    echo "$@"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1; shift ;;
    --quiet)
      QUIET=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1 ;;
  esac
done

run_or_echo() {
  if [[ "${DRY_RUN}" == "1" ]]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

log "Clean build artifacts in ${SCRIPT_DIR}"

if [[ -f "Makefile.simple" ]]; then
  run_or_echo make -f Makefile.simple distclean
else
  log "Skip: Makefile.simple not found"
fi

for f in \
  compile_commands.json \
  compile_commands.riscv.json \
  compile_commands.loongarch.json
 do
  if [[ -e "${f}" ]]; then
    run_or_echo rm -f "${f}"
  elif [[ "${DRY_RUN}" == "1" ]]; then
    echo "[dry-run] skip missing ${f}"
  fi
done

log "Done."
