#!/usr/bin/env bash
set -euo pipefail

source_dir=$1
base_config=$2
fragment=$3
output=$4

cd "$source_dir"
install -m 644 "$base_config" .config
scripts/kconfig/merge_config.sh -m .config "$fragment"
make olddefconfig

missing=$(grep '=y$' "$fragment" | grep -vxFf .config || true)
if [ -n "$missing" ]; then
  printf '[ERROR] kernel options were dropped options=%s\n' "$(echo "$missing" | tr '\n' ' ')" >&2
  exit 1
fi

case "$(uname -m)" in
  aarch64) make -j"$(nproc)" Image && cp arch/arm64/boot/Image "$output" ;;
  *) make -j"$(nproc)" vmlinux && cp vmlinux "$output" ;;
esac
