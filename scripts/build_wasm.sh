#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZIG_CMD="${ZIG_CMD:-zig}"

${ZIG_CMD} build-exe "${ROOT_DIR}/src/wasm_entry.zig" \
  -target wasm32-freestanding \
  -O ReleaseSmall \
  -fno-entry \
  -rdynamic \
  -femit-bin="${ROOT_DIR}/web/iwannadrift.wasm"

ls -lh "${ROOT_DIR}/web/iwannadrift.wasm"
