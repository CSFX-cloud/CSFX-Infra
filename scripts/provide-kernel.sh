#!/usr/bin/env bash
set -euo pipefail

config=$1
arch=$2
cache=$3

kernel=".#nixosConfigurations.${config}.config.boot.kernelPackages.kernel"
outputs=$(nix eval --json "$kernel" --apply 'kernel: [ kernel.out.outPath kernel.modules.outPath ]')
mapfile -t paths < <(jq -r '.[]' <<< "$outputs")

import_from() {
  local path
  for path in "${paths[@]}"; do
    [ -f "$1/$(basename "$path" | cut -c1-32).narinfo" ] || return 1
  done
  nix copy --no-check-sigs --from "file://$1" "${paths[@]}"
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

release=$(gh release list --limit 1 --json tagName -q '.[0].tagName')
if [ -n "$release" ]; then
  gh release download "$release" --pattern "csfx-*-${arch}.tar.zst" --dir "$work"
  mkdir "$work/release"
  zstd -dc "$work"/csfx-*-"${arch}".tar.zst | tar -C "$work/release" -xf -
fi

if [ -n "$release" ] && import_from "$work/release"; then
  echo "[INFO] kernel reused source=release tag=${release} arch=${arch}"
elif import_from "$cache"; then
  echo "[INFO] kernel reused source=cache arch=${arch}"
else
  echo "[INFO] building kernel arch=${arch}"
  nix build -L --no-link "${kernel}.out" "${kernel}.modules"
fi

rm -rf "$cache"
nix copy --to "file://${cache}?compression=zstd" "${paths[@]}"
