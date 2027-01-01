#!/usr/bin/env bash
set -euo pipefail

CLUSTER_CA="${CLUSTER_CA:-/etc/csfx/ca.crt}"
TLS_DIR="${TLS_DIR:-/var/lib/csfx-data/openbao/tls}"
OPENBAO_URL="${OPENBAO_URL:-https://127.0.0.1:8200}"
PRINCIPAL_SOCKET="${PRINCIPAL_SOCKET:-/run/csfx-vault-principals.sock}"
REGISTRY_ROLE_ID="${REGISTRY_ROLE_ID:-/etc/csfx/openbao-registry-role-id}"
REGISTRY_SECRET_ID="${REGISTRY_SECRET_ID:-/etc/csfx/openbao-registry-secret-id}"
GATEWAY_UNIT="${GATEWAY_UNIT:-csfx-api-gateway.service}"
KEY_SEARCH_PATHS=(/etc/csfx /var/lib/csfx-cp /var/lib/private /var/lib/csfx-agent "$TLS_DIR")
FORBIDDEN_ENVIRONMENT='^(CSFX_CA_KEY_PEM|CSFX_CA_CERT_PEM|PATRONI_[A-Z_]*|ETCD_PEER_[A-Z_]*|GARAGE_RPC_SECRET|OPENBAO_SEAL[A-Z_]*)='
FORBIDDEN_CREDENTIALS=(openbao-seal-key garage-env patroni-superuser-password patroni-replication-password etcd-peer-ca.crt etcd-peer-ca.key)
SECRET_FILES=(
  /etc/csfx/openbao-seal-key
  /etc/csfx/openbao-seal-key.cred
  /etc/csfx/openbao-init.json
  /etc/csfx/patroni-superuser-password
  /etc/csfx/patroni-replication-password
  /etc/csfx/etcd-peer.key
  /etc/csfx/garage.env
  /etc/csfx/openbao-registry-client.key
  /etc/csfx/openbao-registry-secret-id
  /var/lib/csfx-agent/agent.key
  "$TLS_DIR/server.key"
)
LEGACY_KEYS=(/var/lib/csfx-cp/ca.key /var/lib/private/csfx-cp/ca.key /etc/csfx/etcd-peer-ca.key)
INTERMEDIATES=("agents|CSFX Agents CA|agents.csfx.invalid" "services|CSFX Services CA|" "zones|CSFX Zones CA|zone" "tickets|CSFX Tickets CA|tickets.csfx.invalid")

failures=0

log() {
  printf '[%s] %s\n' "$1" "$2"
}

fail() {
  log ERROR "$1"
  failures=$((failures + 1))
}

gateway_pid() {
  local pid
  pid=$(systemctl show -p MainPID --value "$GATEWAY_UNIT")
  [ "$pid" != "0" ] || { log ERROR "gateway is not running unit=$GATEWAY_UNIT"; exit 1; }
  printf '%s' "$pid"
}

check_environment() {
  local pid="$1" leaked
  leaked=$(tr '\0' '\n' < "/proc/$pid/environ" | grep -E "$FORBIDDEN_ENVIRONMENT" | cut -d= -f1 || true)
  if [ -n "$leaked" ]; then
    fail "gateway environment carries forbidden variables names=$(printf '%s' "$leaked" | paste -sd, -)"
  else
    log INFO "gateway environment holds no ca, seal, patroni or etcd secrets"
  fi
}

check_credentials() {
  local directory="/run/credentials/$GATEWAY_UNIT" name
  for name in "${FORBIDDEN_CREDENTIALS[@]}"; do
    if [ -e "$directory/$name" ]; then
      fail "gateway credential present name=$name"
    fi
  done
  log INFO "gateway credentials checked present=$(find "$directory" -mindepth 1 -printf "%f\n" | paste -sd, -)"
}

check_file_access() {
  local pid="$1" uid gid file
  uid=$(awk '/^Uid:/ {print $2}' "/proc/$pid/status")
  gid=$(awk '/^Gid:/ {print $2}' "/proc/$pid/status")
  for file in "${SECRET_FILES[@]}"; do
    [ -e "$file" ] || continue
    if nsenter -t "$pid" -m -- setpriv --reuid="$uid" --regid="$gid" --clear-groups test -r "$file" 2> /dev/null; then
      fail "gateway identity can read file=$file uid=$uid"
    fi
  done
  log INFO "gateway identity cannot read seal, patroni, etcd, agent or openbao keys uid=$uid"
}

bao_get() {
  curl -sf --cacert "$CLUSTER_CA" --cert "$TLS_DIR/server.crt" --key "$TLS_DIR/server.key" "$OPENBAO_URL/v1/$1"
}

key_fingerprint() {
  openssl pkey -pubin -outform DER 2> /dev/null | sha256sum | cut -d' ' -f1
}

ca_fingerprints() {
  local purpose id
  openssl x509 -pubkey -noout -in "$CLUSTER_CA" | key_fingerprint
  for purpose in agents services zones tickets; do
    for id in $(bao_get "csfx-pki-$purpose/issuers?list=true" | jq -r '.data.keys[]'); do
      bao_get "csfx-pki-$purpose/issuer/$id/pem" | openssl x509 -pubkey -noout | key_fingerprint
    done
  done
}

check_no_ca_key_files() {
  local key file fingerprint ca_keys matches=0
  for key in "${LEGACY_KEYS[@]}"; do
    if [ -e "$key" ]; then
      fail "legacy ca key still present file=$key"
    fi
  done
  ca_keys=$(ca_fingerprints | sort -u)
  while IFS= read -r -d '' file; do
    grep -q "PRIVATE KEY" "$file" 2> /dev/null || continue
    fingerprint=$(openssl pkey -in "$file" -pubout 2> /dev/null | key_fingerprint)
    if grep -qxF "$fingerprint" <<< "$ca_keys"; then
      fail "file holds a ca private key file=$file"
      matches=$((matches + 1))
    fi
  done < <(find "${KEY_SEARCH_PATHS[@]}" -type f -size -64k -print0 2> /dev/null)
  if [ "$matches" -eq 0 ]; then
    log INFO "no private key of the root or an intermediate is stored on this node ca_keys=$(wc -l <<< "$ca_keys")"
  fi
}

check_agent_certificate_login() {
  local certificate=/var/lib/csfx-agent/agent.crt key=/var/lib/csfx-agent/agent.key status
  if [ ! -s "$certificate" ] || [ ! -s "$key" ]; then
    log INFO "no agent certificate on this node, login check skipped"
    return
  fi
  status=$(curl -s -o /dev/null -w '%{http_code}' --cacert "$CLUSTER_CA" --cert "$certificate" --key "$key" \
    -X POST "$OPENBAO_URL/v1/auth/cert/login") || true
  case "$status" in
    400 | 403) log INFO "openbao refuses the agent certificate status=$status" ;;
    *) fail "openbao did not refuse the agent certificate status=$status file=$certificate" ;;
  esac
}

check_gateway_ssh_signing() {
  local directory="/run/credentials/$GATEWAY_UNIT" token path capabilities
  local client=(-s --cacert "$CLUSTER_CA" --cert "$TLS_DIR/server.crt" --key "$TLS_DIR/server.key")
  token=$(jq -n --rawfile role "$directory/openbao-role-id" --rawfile secret "$directory/openbao-secret-id" \
    '{role_id: ($role | rtrimstr("\n")), secret_id: ($secret | rtrimstr("\n"))}' \
    | curl "${client[@]}" -X POST -d @- "$OPENBAO_URL/v1/auth/approle/login" | jq -r '.auth.client_token // empty')
  [ -n "$token" ] || { fail "gateway approle login failed"; return; }
  for path in csfx-ssh/sign/admin csfx-ssh/issue/admin csfx-ssh/config/ca csfx-ssh/roles/admin \
    csfx-cluster/data/ssh-approvers csfx-cluster/data/ssh-sudo-keys; do
    capabilities=$(jq -n --arg path "$path" '{paths: [$path]}' \
      | curl "${client[@]}" -H "X-Vault-Token: $token" -X POST -d @- "$OPENBAO_URL/v1/sys/capabilities-self" \
      | jq -r --arg path "$path" '.data[$path] // [] | join(",")')
    [ "$capabilities" = deny ] || fail "gateway approle reaches the ssh authority path=$path capabilities=$capabilities"
  done
  log INFO "gateway approle checked against the ssh authority"
}

check_ssh_sudo() {
  id csfx > /dev/null 2>&1 || { log INFO "ssh is not enabled on this node, sudo check skipped"; return; }
  if setpriv --reuid=csfx --regid=csfx --init-groups /run/wrappers/bin/sudo -n true 2> /dev/null; then
    fail "the ssh user reaches root without a second factor"
  else
    log INFO "sudo refuses the ssh user without a second factor"
  fi
}

registry_call() {
  curl -s --cacert "$CLUSTER_CA" --cert "$TLS_DIR/server.crt" --key "$TLS_DIR/server.key" \
    -H "X-Vault-Token: $1" -X "$2" --data "$4" "${@:5}" "$OPENBAO_URL/v1/$3"
}

check_registry_token() {
  local role=csfx-vault-isolation-probe credentials token status method path body
  credentials=$(jq -n --rawfile role "$REGISTRY_ROLE_ID" --rawfile secret "$REGISTRY_SECRET_ID" \
    '{role_id: ($role | rtrimstr("\n")), secret_id: ($secret | rtrimstr("\n"))}')
  token=$(registry_call "" POST auth/approle/login "$credentials" | jq -r '.auth.client_token // empty') || true
  if [ -z "$token" ]; then
    fail "registry login failed, its openbao rights are unchecked"
    return
  fi
  while IFS='|' read -r method path body; do
    status=$(registry_call "$token" "$method" "$path" "$body" -o /dev/null -w '%{http_code}') || true
    if [ "$status" = 403 ]; then
      log INFO "openbao refuses the registry path=$path"
    else
      fail "openbao did not refuse the registry status=$status path=$path"
    fi
  done << REQUESTS
PUT|sys/policies/acl/$role|{"policy":"path \\"csfx-cluster/*\\" { capabilities = [\\"read\\"] }"}
POST|auth/approle/role/$role|{"token_policies":["csfx-node"]}
POST|csfx-pki-agents/sign/master|{"common_name":"probe.agents.csfx.invalid"}
REQUESTS
  registry_call "$token" POST auth/token/revoke-self '{}' > /dev/null || true
}

check_vault_principals() {
  local id=00000000-0000-0000-0000-000000000000 request expected reply
  while IFS='|' read -r request expected; do
    reply=$(printf '%s\n' "$request" | socat -t 60 - "UNIX-CONNECT:$PRINCIPAL_SOCKET") || true
    if [ "$reply" = "$expected" ]; then
      log INFO "vault principal helper answered request=\"$request\" reply=\"$reply\""
    else
      fail "vault principal helper answered request=\"$request\" reply=\"$reply\" expected=\"$expected\""
    fi
  done << REQUESTS
apply $id $id isolation-probe PROBE_*|ok
apply $id $id isolation-probe ../../sys|error invalid scope
remove $id $id isolation-probe|ok
REQUESTS
}

check_intermediate() {
  local purpose="$1" name="$2" domain="$3" pem text
  pem=$(bao_get "csfx-pki-$purpose/ca/pem") || { fail "intermediate missing purpose=$purpose"; return; }
  text=$(printf '%s' "$pem" | openssl x509 -noout -text)
  printf '%s' "$pem" | openssl verify -CAfile "$CLUSTER_CA" > /dev/null || fail "intermediate does not chain to the root purpose=$purpose"
  grep -q "CN *= *$name" <<< "$(printf '%s' "$pem" | openssl x509 -noout -subject)" || fail "intermediate has an unexpected name purpose=$purpose"
  grep -q "pathlen:0" <<< "$text" || fail "intermediate may sign further authorities purpose=$purpose"
  if [ -n "$domain" ] && ! grep -A3 "Name Constraints" <<< "$text" | grep -q "DNS:"; then
    fail "intermediate is not name constrained purpose=$purpose"
  fi
  log INFO "intermediate verified purpose=$purpose name=\"$name\""
}

main() {
  local pid entry purpose name domain
  pid=$(gateway_pid)
  check_environment "$pid"
  check_credentials
  check_file_access "$pid"
  check_agent_certificate_login
  check_gateway_ssh_signing
  check_ssh_sudo
  check_registry_token
  check_vault_principals
  for entry in "${INTERMEDIATES[@]}"; do
    IFS='|' read -r purpose name domain <<< "$entry"
    check_intermediate "$purpose" "$name" "$domain"
  done
  check_no_ca_key_files
  if [ "$failures" -gt 0 ]; then
    log ERROR "pki isolation check failed failures=$failures"
    exit 1
  fi
  log INFO "pki isolation check passed"
}

main "$@"
