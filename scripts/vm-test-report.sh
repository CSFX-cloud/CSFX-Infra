#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="$1"
CHECK="$2"
RUN_URL="$3"
MAX_BYTES=60000

clean_log() {
  sed -E -e 's/\x1b\[[0-9;]*[A-Za-z]//g' -e 's/^vm-test-run-[^>]*> //' "$LOG_FILE"
}

diagnostics() {
  clean_log | awk '/CSFX-DIAGNOSTICS-END/ { keep = 0 } keep { print } /CSFX-DIAGNOSTICS-BEGIN/ { keep = 1 }' | tail -n 200
}

section() {
  printf '<details><summary>%s</summary>\n\n```text\n%s\n```\n\n</details>\n\n' "$1" "$2"
}

{
  printf '### VM test `%s` failed\n\n' "$CHECK"
  printf 'Run: %s\n\n' "$RUN_URL"
  section "Failure" "$(clean_log | tail -n 80)"
  section "Node diagnostics" "$(diagnostics)"
} | head -c "$MAX_BYTES"
