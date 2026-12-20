#!/usr/bin/env bash
set -euo pipefail

tag=$1
key_file=$2
repo=${CSFX_RELEASE_REPO:-CSFX-cloud/CSFX-Infra}
script_dir=$(cd "$(dirname "$0")" && pwd)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(umask 077; cat "$key_file" > "$work/offline.key")

gh release download "$tag" --repo "$repo" --dir "$work" --pattern 'manifest-*.json' --pattern 'manifest-*.json.sig'

for manifest in "$work"/manifest-*.json; do
  "$script_dir/sign-manifest.sh" "$manifest" "$work/offline.key"
  echo "[INFO] countersigned manifest=$(basename "$manifest") tag=$tag"
done

gh release upload "$tag" --repo "$repo" --clobber "$work"/manifest-*.json.sig
