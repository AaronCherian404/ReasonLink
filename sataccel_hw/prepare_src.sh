#!/usr/bin/env bash
# Copy SAT-Accel's pinned kernel sources to build/src and apply our patches
# (patches/*.patch, in order). The submodule itself stays untouched.
# Usage (from sataccel_hw/): bash prepare_src.sh [sim]
#   sim: build/src_sim instead, with patches/sim/*.patch on top (test hooks for
#        the functional model only, e.g. the resident-base boundary study; they
#        sit under #ifndef __SYNTHESIS__ and never reach the hardware)
set -euo pipefail
cd "$(dirname "$0")"
UPSTREAM=../third_party/FPGA25_SAT_Accel/src
OUT=build/src
[ "${1:-}" = sim ] && OUT=build/src_sim
rm -rf "$OUT" && mkdir -p "$OUT"
for f in "$UPSTREAM"/*.cpp "$UPSTREAM"/*.h; do
  case "$(basename "$f")" in host.cpp|xcl2.cpp|xcl2.hpp) continue ;; esac   # host side, not kernels
  tr -d '\r' < "$f" > "$OUT/$(basename "$f")"
done
shopt -s nullglob
PATCHES=(patches/*.patch)
[ "${1:-}" = sim ] && PATCHES+=(patches/sim/*.patch)
for p in "${PATCHES[@]}"; do
  echo "applying $p"
  patch -s -d "$OUT" -p1 < "$p"
done
echo "$OUT ready ($(ls "$OUT" | wc -l) files)"
