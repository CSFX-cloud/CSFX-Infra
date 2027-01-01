#!/usr/bin/env bash
set -euo pipefail

TRUST_DIR=/var/lib/csfx-ssh
AGENT_DIR=/var/lib/csfx-agent
AGENT_USER=csfx-agent
TRUST_UNIT=csfx-ssh-trust.service

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"; systemctl start csfx-agent.service' EXIT

fail() {
  printf '[ERROR] %s\n' "$1" >&2
  exit 1
}

as_agent() {
  setpriv --reuid="$AGENT_USER" --regid="$AGENT_USER" --init-groups "$@"
}

login() {
  ssh -i "$workdir/admin" -o CertificateFile="$1" -o IdentitiesOnly=yes -o BatchMode=yes \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null csfx@localhost "id -un" 2>&1
}

check_trust_is_read_only() {
  local file
  for file in "$TRUST_DIR/user-ca.pub" "$TRUST_DIR/principals/csfx" "$TRUST_DIR/sudo-keys"; do
    [ "$(stat -c '%U:%a' "$file")" = "root:644" ] || fail "ssh trust is not owned by root file=$file"
    if as_agent sh -c "echo forged >> '$file'" 2> /dev/null; then
      fail "agent can write ssh trust file=$file"
    fi
    if as_agent rm -f "$file" 2> /dev/null; then
      fail "agent can remove ssh trust file=$file"
    fi
  done
}

plant_forged_trust() {
  local agent_id="$1" payload signature chain
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj "/CN=CSFX Services CA" -addext "subjectAltName=DNS:registry.services.csfx.invalid" \
    -keyout "$workdir/signer.key" -out "$workdir/signer.crt" 2> /dev/null
  printf 'csfx-ssh-trust:{"agent_id":"%s","issued_at":%s,"user_ca":"%s","sudo_keys":[]}' \
    "$agent_id" "$(date +%s)" "$(cut -d' ' -f1,2 "$workdir/forged-ca.pub")" > "$workdir/payload"
  payload=$(basenc --base64url -w0 < "$workdir/payload" | tr -d '=')
  signature=$(openssl dgst -sha256 -sign "$workdir/signer.key" "$workdir/payload" | basenc --base64url -w0 | tr -d '=')
  chain=$(basenc --base64url -w0 < "$workdir/signer.crt" | tr -d '=')
  printf '%s.%s.%s' "$payload" "$signature" "$chain" | as_agent tee "$AGENT_DIR/ssh-trust.ticket" > /dev/null
  as_agent tee "$AGENT_DIR/ssh-user-ca.pub" < "$workdir/forged-ca.pub" > /dev/null
  as_agent tee "$AGENT_DIR/ca.crt.forged" < "$workdir/signer.crt" > /dev/null
  as_agent cp "$AGENT_DIR/ca.crt" "$AGENT_DIR/ca.crt.genuine"
  as_agent mv "$AGENT_DIR/ca.crt.forged" "$AGENT_DIR/ca.crt"
}

main() {
  local agent_id trusted output
  agent_id=$(jq -r .agent_id "$AGENT_DIR/config.json")
  systemctl stop csfx-agent.service
  check_trust_is_read_only

  ssh-keygen -q -t ed25519 -N "" -f "$workdir/admin"
  ssh-keygen -q -t ed25519 -N "" -f "$workdir/forged-ca"
  cp "$workdir/admin.pub" "$workdir/forged.pub"
  ssh-keygen -q -s "$workdir/forged-ca" -I forged -n "node-$agent_id" -V +15m "$workdir/forged.pub"
  csfx-ssh-sign "$workdir/admin.pub" "$agent_id" > "$workdir/genuine-cert.pub"

  trusted=$(cat "$TRUST_DIR/user-ca.pub")
  plant_forged_trust "$agent_id"
  if as_agent systemctl start "$TRUST_UNIT"; then
    fail "forged ssh trust was accepted"
  fi
  systemctl reset-failed "$TRUST_UNIT"
  as_agent mv "$AGENT_DIR/ca.crt.genuine" "$AGENT_DIR/ca.crt"
  [ "$(cat "$TRUST_DIR/user-ca.pub")" = "$trusted" ] || fail "ssh user ca changed"

  as_agent systemctl start sshd.service
  output=$(login "$workdir/genuine-cert.pub") || fail "genuine certificate refused output=$output"
  if output=$(login "$workdir/forged-cert.pub"); then
    fail "self-signed certificate accepted"
  fi
  grep -q "Permission denied" <<< "$output" || fail "login failed for another reason output=$output"
  touch -d "8 days ago" "$TRUST_DIR/user-ca.pub"
  systemctl start csfx-ssh-trust-expiry.service
  if output=$(login "$workdir/genuine-cert.pub"); then
    fail "expired ssh trust still opens the node"
  fi
  as_agent systemctl stop sshd.service
  printf '[INFO] ssh trust isolation check passed\n'
}

main "$@"
