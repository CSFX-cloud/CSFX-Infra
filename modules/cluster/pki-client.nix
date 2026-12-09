{ pkgs, bao, clusterCa, tlsDir, peersFile, apiPort }:

let
  openssl = "${pkgs.openssl}/bin/openssl";
  coreutils = "${pkgs.coreutils}/bin";
in
''
  export BAO_TLS_SERVER_NAME=openbao.csfx.invalid
  PKI_ADDR=""
  PKI_CA=${clusterCa}
  PKI_CERT=""
  PKI_KEY=""
  PKI_TOKEN=""
  PKI_LOGGED_IN=0

  pki_bao() {
    BAO_ADDR="$PKI_ADDR" BAO_CACERT="$PKI_CA" BAO_CLIENT_CERT="$PKI_CERT" BAO_CLIENT_KEY="$PKI_KEY" \
      BAO_TOKEN="$PKI_TOKEN" ${bao} "$@"
  }

  pki_nodes() {
    echo "https://127.0.0.1:${toString apiPort}"
    if [ -s ${peersFile} ]; then
      ${coreutils}/cat ${peersFile}
    fi
  }

  pki_verifies() {
    [ -s ${clusterCa} ] && [ -s "$1" ] \
      && ${openssl} verify -CAfile ${clusterCa} -untrusted "$1" "$1" > /dev/null 2>&1 \
      && ${openssl} x509 -checkend 60 -noout -in "$1" > /dev/null 2>&1
  }

  pki_local_server_name() {
    if ${openssl} x509 -noout -ext subjectAltName -in ${tlsDir}/server.crt 2> /dev/null \
      | ${pkgs.gnugrep}/bin/grep -q 'DNS:openbao.csfx.invalid'; then
      export BAO_TLS_SERVER_NAME=openbao.csfx.invalid
    else
      unset BAO_TLS_SERVER_NAME
    fi
  }

  pki_identities() {
    local certificate key role
    while read -r certificate key role; do
      pki_verifies "$certificate" && [ -s "$key" ] && echo "$certificate $key $role"
    done <<EOF
  ${tlsDir}/server.crt ${tlsDir}/server.key csfx-node
  /var/lib/csfx-agent/agent.crt /var/lib/csfx-agent/agent.key csfx-master-join
  EOF
  }

  pki_login() {
    [ -n "$PKI_TOKEN" ] && return 0
    local certificate key role node token
    while read -r certificate key role; do
      for node in $(pki_nodes); do
        token=$(BAO_ADDR="$node" BAO_CACERT=${clusterCa} BAO_CLIENT_CERT="$certificate" BAO_CLIENT_KEY="$key" \
          ${bao} login -method=cert -token-only -no-store name="$role" 2> /dev/null) || continue
        PKI_ADDR="$node"
        PKI_CERT="$certificate"
        PKI_KEY="$key"
        PKI_TOKEN="$token"
        PKI_LOGGED_IN=1
        return 0
      done
    done < <(pki_identities)
    echo "[WARN] no openbao node accepted a node identity" >&2
    return 1
  }

  pki_logout() {
    if [ "$PKI_LOGGED_IN" = "1" ]; then
      pki_bao token revoke -self > /dev/null 2>&1 || echo "[WARN] openbao login token could not be revoked" >&2
      PKI_LOGGED_IN=0
    fi
  }
  trap pki_logout EXIT

  pki_issuers() {
    local purpose="$1" target="$2" certificate key node staging id ids
    staging=$(${coreutils}/mktemp)
    while read -r certificate key _; do
      for node in $(pki_nodes); do
        ids=$(${pkgs.curl}/bin/curl -sf --cacert ${clusterCa} --cert "$certificate" --key "$key" \
          --connect-to "openbao.csfx.invalid:${toString apiPort}:''${node#https://}" \
          "https://openbao.csfx.invalid:${toString apiPort}/v1/csfx-pki-$purpose/issuers?list=true" \
          | ${pkgs.jq}/bin/jq -r '.data.keys[]') || continue
        : > "$staging"
        for id in $ids; do
          ${pkgs.curl}/bin/curl -sf --cacert ${clusterCa} --cert "$certificate" --key "$key" \
            --connect-to "openbao.csfx.invalid:${toString apiPort}:''${node#https://}" \
            "https://openbao.csfx.invalid:${toString apiPort}/v1/csfx-pki-$purpose/issuer/$id/pem" >> "$staging" || continue 2
          echo >> "$staging"
        done
        ${coreutils}/install -m 0644 "$staging" "$target"
        ${coreutils}/rm -f "$staging"
        return 0
      done
    done < <(pki_identities)
    ${coreutils}/rm -f "$staging"
    return 1
  }

  pki_current() {
    local certificate="$1" key="$2" names="$3" window="$4"
    pki_verifies "$certificate" && [ -s "$key" ] \
      && [ "$(${coreutils}/cat "$certificate.sans" 2> /dev/null)" = "$names" ] \
      && ${openssl} x509 -checkend "$window" -noout -in "$certificate" > /dev/null 2>&1
  }

  pki_sign() {
    local role="$1" common_name="$2" alt_names="$3" ip_sans="$4" ttl="$5" certificate="$6" key="$7"
    local workdir
    workdir=$(${coreutils}/mktemp -d)
    ${openssl} req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout "$workdir/key.pem" -subj "/CN=$common_name" -out "$workdir/request.pem" 2> /dev/null
    if ! pki_bao write -format=json "csfx-pki-services/sign/$role" csr=@"$workdir/request.pem" \
      common_name="$common_name" alt_names="$alt_names" ip_sans="$ip_sans" ttl="$ttl" > "$workdir/response.json"; then
      ${coreutils}/rm -rf "$workdir"
      echo "[ERROR] certificate signing refused role=$role" >&2
      return 1
    fi
    ${pkgs.jq}/bin/jq -r '.data.certificate, .data.issuing_ca' "$workdir/response.json" > "$workdir/certificate.pem"
    ${coreutils}/install -m 0600 "$workdir/key.pem" "$key"
    ${coreutils}/install -m 0644 "$workdir/certificate.pem" "$certificate"
    printf '%s' "$alt_names;$ip_sans" > "$certificate.sans"
    ${coreutils}/rm -rf "$workdir"
    echo "[INFO] certificate issued role=$role name=$common_name"
  }

  pki_ensure() {
    local role="$1" common_name="$2" alt_names="$3" ip_sans="$4" ttl="$5" certificate="$6" key="$7" window="$8"
    if pki_current "$certificate" "$key" "$alt_names;$ip_sans" "$window"; then
      return 1
    fi
    pki_login || return 2
    pki_sign "$role" "$common_name" "$alt_names" "$ip_sans" "$ttl" "$certificate" "$key" || return 2
  }

  pki_retire() {
    local key="$1" certificate="$2"
    shift 2
    [ -e "$key" ] || return 0
    ${openssl} x509 -noout -issuer -nameopt RFC2253 -in "$certificate" 2> /dev/null \
      | ${pkgs.gnugrep}/bin/grep -q 'CN=CSFX Services CA' || return 0
    ${coreutils}/shred -u "$key"
    ${coreutils}/rm -f "$@"
    echo "[INFO] legacy ca key removed file=$key"
  }
''
