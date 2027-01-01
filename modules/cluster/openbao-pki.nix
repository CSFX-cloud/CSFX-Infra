{ pkgs, pkiClient, paths, zone, meshCidr }:

let
  jq = "${pkgs.jq}/bin/jq";
  coreutils = "${pkgs.coreutils}/bin";
  boundCidrs = "127.0.0.1/32,${meshCidr}";
  identities = import ./service-identities.nix;
  sshApproversPath = "csfx-cluster/data/ssh-approvers";
  sshSudoKeysPath = "csfx-cluster/data/ssh-sudo-keys";
  sshSudoApplication = "ssh:csfx-sudo";
  serviceIssuePath = service: "csfx-pki-services/issue/service-${service}";
  clientDomains = builtins.concatStringsSep "," (map (identity: "${identity.client}.csfx.invalid") identities);

  servicePolicy = identity: pkgs.writeText "csfx-service-${identity.service}.hcl"
    (issueCapability (serviceIssuePath identity.service));

  serviceAuthority = builtins.concatStringsSep "\n" (map
    (identity: ''
      pki_bao write csfx-pki-services/roles/service-${identity.service} ${leaf} allowed_domains=${identity.service}.services.csfx.invalid \
        allow_bare_domains=true allow_subdomains=false allow_localhost=false allow_ip_sans=false server_flag=false client_flag=true \
        ttl=1h max_ttl=24h > /dev/null
      pki_bao policy write csfx-service-${identity.service} ${servicePolicy identity} > /dev/null
      pki_bao write auth/cert/certs/csfx-service-${identity.service} certificate=@${paths.clusterCa} \
        allowed_common_names=${identity.client}.csfx.invalid token_policies=csfx-service-${identity.service} \
        token_ttl=15m token_max_ttl=15m token_bound_cidrs=${boundCidrs} > /dev/null
    '')
    identities);

  clientNames = builtins.concatStringsSep " " (map (identity: identity.client) identities);
  serviceUnits = builtins.concatStringsSep " " (map (identity: "${identity.unit}.service") identities);
  issueCapability = path: ''
    path "${path}" {
      capabilities = ["update"]
    }
  '';

  gatewayPolicy = pkgs.writeText "csfx-gateway.hcl" (''
    path "csfx-kv/*" {
      capabilities = ["create", "read", "update", "patch", "delete", "list"]
    }
    path "auth/approle/role/csfx-vault-*" {
      capabilities = ["read", "update"]
      denied_parameters = {
        "token_policies" = []
        "policies" = []
      }
    }
  '' + issueCapability "csfx-pki-services/issue/gateway"
  + issueCapability (serviceIssuePath "api-gateway")
  + issueCapability "csfx-pki-zones/issue/zone");

  registryPolicy = pkgs.writeText "csfx-registry.hcl" (''
    path "auth/approle/role/csfx-master-join/secret-id" {
      capabilities = ["update"]
    }
    path "csfx-ssh/config/ca" {
      capabilities = ["read"]
    }
    path "${sshApproversPath}" {
      capabilities = ["read"]
    }
    path "${sshSudoKeysPath}" {
      capabilities = ["read"]
    }
  '' + issueCapability "csfx-ssh/sign/admin"
  + issueCapability "csfx-pki-agents/sign/agent"
  + issueCapability "csfx-pki-tickets/sign/signer"
  + issueCapability (serviceIssuePath "registry"));

  nodeRules = ''
    path "csfx-cluster/data/bundle" {
      capabilities = ["read"]
    }
    path "sys/policies/acl/csfx-vault-*" {
      capabilities = ["create", "update", "delete"]
    }
    path "auth/approle/role/csfx-vault-*" {
      capabilities = ["create", "update", "delete"]
    }
  '' + issueCapability "csfx-pki-services/sign/openbao-server"
  + issueCapability "csfx-pki-services/sign/etcd-peer"
  + issueCapability "csfx-pki-services/sign/client";

  nodePolicy = pkgs.writeText "csfx-node.hcl" nodeRules;

  intermediates = [
    { purpose = "agents"; name = "CSFX Agents CA"; domains = "agents.csfx.invalid"; }
    { purpose = "services"; name = "CSFX Services CA"; domains = ""; }
    { purpose = "zones"; name = "CSFX Zones CA"; domains = zone; }
    { purpose = "tickets"; name = "CSFX Tickets CA"; domains = "tickets.csfx.invalid"; }
  ];

  intermediateCase = builtins.concatStringsSep "\n" (map
    (entry: ''      ${entry.purpose}) printf '%s|%s' ${pkgs.lib.escapeShellArg entry.name} ${pkgs.lib.escapeShellArg entry.domains} ;;'')
    intermediates);

  sshAdminRole = pkgs.writeText "csfx-ssh-admin.json" (builtins.toJSON {
    key_type = "ca";
    allow_user_certificates = true;
    allow_host_certificates = false;
    allowed_users = "*";
    allow_user_key_ids = true;
    allowed_extensions = "permit-pty,permit-agent-forwarding";
    default_extensions = { permit-pty = ""; permit-agent-forwarding = ""; };
    ttl = "15m";
    max_ttl = "15m";
  });

  leaf = "key_type=ec key_bits=256 no_store=true use_csr_common_name=false use_csr_sans=false key_usage=DigitalSignature";

  rootToken = ''
    intermediate_identity() {
      case "$1" in
    ${intermediateCase}
        *) return 1 ;;
      esac
    }

    root_generation() {
      PKI_ADDR="https://127.0.0.1:${toString paths.rootGenerationPort}" pki_bao operator generate-root "$@"
    }

    openbao_active() {
      [ "$(PKI_ADDR="https://127.0.0.1:${toString paths.rootGenerationPort}" pki_bao status -format=json 2> /dev/null \
        | ${jq} -r '.is_self')" = "true" ]
    }

    root_token() {
      local stored attempt nonce otp key encoded
      stored=$(${jq} -r '.root_token // empty' ${paths.initFile})
      if [ -n "$stored" ]; then
        ${jq} 'del(.root_token)' ${paths.initFile} > ${paths.initFile}.next
        ${coreutils}/mv ${paths.initFile}.next ${paths.initFile}
        printf '%s' "$stored"
        return 0
      fi
      root_generation -cancel > /dev/null 2>&1 || true
      attempt=$(root_generation -init -format=json)
      nonce=$(printf '%s' "$attempt" | ${jq} -r '.nonce')
      otp=$(printf '%s' "$attempt" | ${jq} -r '.otp')
      for key in $(${jq} -r '.recovery_keys_b64[]' ${paths.initFile} | ${coreutils}/head -n "$(${jq} -r '.recovery_keys_threshold // 3' ${paths.initFile})"); do
        encoded=$(printf '%s' "$key" | root_generation -nonce="$nonce" -format=json - | ${jq} -r '.encoded_token // .encoded_root_token // empty')
      done
      [ -n "$encoded" ] || { echo "[ERROR] recovery keys did not produce a root token" >&2; return 1; }
      printf '%s' "$encoded" | root_generation -decode=- -otp="$otp" -format=json | ${jq} -r '.token'
    }

    root_session() {
      [ -s ${paths.initFile} ] || { echo "[ERROR] recovery keys are not on this node file=${paths.initFile}" >&2; exit 78; }
      PKI_ADDR="https://127.0.0.1:${toString paths.apiPort}"
      PKI_CA=${paths.tlsDir}/ca.crt
      PKI_CERT=${paths.tlsDir}/server.crt
      PKI_KEY=${paths.tlsDir}/server.key
      pki_local_server_name
      openbao_active || { echo "[ERROR] run $1 on the active openbao node" >&2; exit 69; }
      PKI_TOKEN=$(root_token)
    }

    has_issuer() {
      pki_bao list -format=json "$1/issuers" 2> /dev/null | ${jq} -e 'length > 0' > /dev/null
    }

    create_intermediate() {
      local purpose="$1" identity name domains workdir issuer
      identity=$(intermediate_identity "$purpose") || { echo "[ERROR] unknown intermediate purpose=$purpose" >&2; return 1; }
      name="''${identity%%|*}"
      domains="''${identity#*|}"
      workdir=$(${coreutils}/mktemp -d)
      pki_bao write -field=csr "csfx-pki-$purpose/intermediate/generate/internal" \
        common_name="$name" key_type=ec key_bits=256 > "$workdir/request.pem"
      pki_bao write -field=certificate csfx-pki-root/root/sign-intermediate csr=@"$workdir/request.pem" \
        common_name="$name" ttl=43800h max_path_length=0 format=pem \
        ''${domains:+permitted_dns_domains="$domains"} > "$workdir/certificate.pem"
      issuer=$(pki_bao write -format=json "csfx-pki-$purpose/intermediate/set-signed" certificate=@"$workdir/certificate.pem" \
        | ${jq} -r '.data.imported_issuers[0]')
      pki_bao write "csfx-pki-$purpose/config/issuers" default="$issuer" > /dev/null
      ${coreutils}/rm -rf "$workdir"
      echo "[INFO] intermediate issued purpose=$purpose issuer=$issuer"
    }
  '';

  publishBundle = ''
    bundle_value() {
      ${pkgs.gnused}/bin/sed -n "s/^$1=//p" "$2" | ${coreutils}/head -n 1
    }

    bundle_secrets() {
      B_JWT=$(bundle_value JWT_SECRET ${paths.cpEnv}) \
      B_GARAGE_ADMIN=$(bundle_value GARAGE_ADMIN_TOKEN ${paths.cpEnv}) \
      B_OBJECT_KEY=$(bundle_value OBJECT_STORAGE_ENCRYPTION_KEY ${paths.cpEnv}) \
      B_JWT_ACCEPTED=$(bundle_value JWT_SECRET_ACCEPTED ${paths.cpEnv}) \
      B_DB_ACCEPTED=$(bundle_value DATABASE_PASSWORD_ACCEPTED ${paths.cpEnv}) \
      B_SECRET_KEY=$(bundle_value CSFX_SECRET_KEY ${paths.cpEnv}) \
      B_GENERATION=$(${coreutils}/cat ${paths.generationFile} 2> /dev/null) \
      B_DB=$(bundle_value DATABASE_URL ${paths.cpEnv} | ${pkgs.gnused}/bin/sed 's|.*://[^:]*:\([^@]*\)@.*|\1|') \
      B_SITE=$(bundle_value CSFX_SITE_SECRET ${paths.cpEnv}) \
      B_GARAGE_RPC=$(bundle_value GARAGE_RPC_SECRET ${paths.garageEnv}) \
      B_CEPH_FSID=$(bundle_value CEPH_FSID ${paths.cephEnv} 2> /dev/null) \
      B_CEPH_MON=$(bundle_value CEPH_MON_SECRET ${paths.cephEnv} 2> /dev/null) \
      B_CEPH_ADMIN=$(bundle_value CEPH_ADMIN_SECRET ${paths.cephEnv} 2> /dev/null) \
      B_PG_SUPER=$(${coreutils}/cat ${paths.superuserPasswordFile}) \
      B_PG_REPLICATION=$(${coreutils}/cat ${paths.replicationPasswordFile}) \
      B_SEAL=$(${paths.readSealKey}) \
      B_GATEWAY_ROLE=$(${coreutils}/cat ${paths.roleIdFile}) \
      B_GATEWAY_SECRET=$(${coreutils}/cat ${paths.secretIdFile}) \
      B_REGISTRY_ROLE=$(${coreutils}/cat ${paths.registryRoleIdFile}) \
      B_REGISTRY_SECRET=$(${coreutils}/cat ${paths.registrySecretIdFile}) \
      ${jq} -n '{data: ({
        jwt_secret: env.B_JWT, garage_admin_token: env.B_GARAGE_ADMIN,
        object_storage_encryption_key: env.B_OBJECT_KEY, db_password: env.B_DB,
        garage_rpc_secret: env.B_GARAGE_RPC, patroni_superuser_password: env.B_PG_SUPER,
        patroni_replication_password: env.B_PG_REPLICATION, openbao_seal_key: env.B_SEAL,
        gateway_role_id: env.B_GATEWAY_ROLE, gateway_secret_id: env.B_GATEWAY_SECRET,
        registry_role_id: env.B_REGISTRY_ROLE, registry_secret_id: env.B_REGISTRY_SECRET,
        site_secret: env.B_SITE, ceph_fsid: env.B_CEPH_FSID,
        ceph_mon_secret: env.B_CEPH_MON, ceph_admin_secret: env.B_CEPH_ADMIN,
        jwt_secret_accepted: env.B_JWT_ACCEPTED, db_password_accepted: env.B_DB_ACCEPTED,
        secret_key: env.B_SECRET_KEY, rotation_generation: env.B_GENERATION
      } | with_entries(select(.value != "")))}'
    }

    bundle_digest() {
      local required
      for required in ${paths.cpEnv} ${paths.garageEnv} ${paths.sealCredential} ${paths.roleIdFile} ${paths.registryRoleIdFile}; do
        [ -s "$required" ] || return 0
      done
      ${paths.readSealKey} > /dev/null || return 0
      bundle_secrets | ${coreutils}/sha256sum | ${coreutils}/cut -d' ' -f1
    }

    bundle_changed() {
      [ "$(bundle_digest)" != "$(${coreutils}/cat ${paths.bundleDigestFile} 2> /dev/null)" ]
    }

    published_generation() {
      pki_bao read -format=json csfx-cluster/data/bundle 2> /dev/null | ${jq} -r '.data.data.rotation_generation // "0"' || true
    }

    publish_bundle() {
      local digest staging published
      digest=$(bundle_digest)
      [ -n "$digest" ] || return 0
      published=$(published_generation)
      if [ "''${published:-0}" -gt "$(${coreutils}/cat ${paths.generationFile} 2> /dev/null || echo 0)" ]; then
        echo "[INFO] cluster bundle holds newer secrets, publishing waits until this node applied them"
        return 0
      fi
      staging=$(${coreutils}/mktemp)
      bundle_secrets > "$staging"
      pki_bao write csfx-cluster/data/bundle @"$staging" > /dev/null
      ${coreutils}/rm -f "$staging"
      printf '%s' "$digest" > ${paths.bundleDigestFile}
      echo "[INFO] cluster bundle published"
    }
  '';

  setupScript = pkgs.writeShellScript "csfx-openbao-pki" ''
        set -euo pipefail
        umask 077

        ${pkiClient}
        ${rootToken}
        ${publishBundle}

        marker="$(${coreutils}/basename "$0")"
        if [ ! -s ${paths.initFile} ]; then
          exit 0
        fi
        if [ "$(${coreutils}/cat ${paths.markerFile} 2> /dev/null)" = "$marker" ] && pki_verifies ${paths.tlsDir}/server.crt \
          && ! bundle_changed; then
          exit 0
        fi

        PKI_ADDR="https://127.0.0.1:${toString paths.apiPort}"
        PKI_CA=${paths.tlsDir}/ca.crt
        PKI_CERT=${paths.tlsDir}/server.crt
        PKI_KEY=${paths.tlsDir}/server.key
        pki_local_server_name
        if ! openbao_active; then
          echo "[WARN] cluster pki setup deferred, this node is an openbao standby"
          exit 0
        fi
        session=$(${coreutils}/mktemp -d /run/csfx-openbao/pki-session.XXXXXX)
        ${coreutils}/install -m 0600 ${paths.tlsDir}/server.crt "$session/client.crt"
        ${coreutils}/install -m 0600 ${paths.tlsDir}/server.key "$session/client.key"
        PKI_CERT="$session/client.crt"
        PKI_KEY="$session/client.key"
        trap '${coreutils}/rm -rf "$session"' EXIT
        PKI_TOKEN=$(root_token)
        trap 'pki_bao token revoke -self > /dev/null 2>&1 || true; ${coreutils}/rm -rf "$session"' EXIT

        enable_mount() {
          local path="$1" type="$2"
          shift 2
          pki_bao secrets list -format=json | ${jq} -e --arg path "$path/" 'has($path)' > /dev/null \
            || pki_bao secrets enable -path="$path" "$@" "$type"
        }

        enable_auth() {
          pki_bao auth list -format=json | ${jq} -e --arg path "$1/" 'has($path)' > /dev/null \
            || pki_bao auth enable "$1"
        }

        enable_mount csfx-kv kv -version=2
        enable_mount csfx-cluster kv -version=2
        enable_mount csfx-pki-root pki -max-lease-ttl=87600h
        for purpose in agents services zones tickets; do
          enable_mount "csfx-pki-$purpose" pki -max-lease-ttl=43800h
        done
        enable_mount csfx-ssh ssh
        enable_auth approle
        enable_auth cert

        if ! has_issuer csfx-pki-root; then
          if [ -s ${paths.legacyCaKey} ] && [ -s ${paths.legacyCaCert} ]; then
            ${coreutils}/cat ${paths.legacyCaCert} ${paths.legacyCaKey} > /run/csfx-openbao/root-bundle.pem
            pki_bao write csfx-pki-root/config/ca pem_bundle=@/run/csfx-openbao/root-bundle.pem > /dev/null
            ${pkgs.coreutils}/bin/shred -u /run/csfx-openbao/root-bundle.pem
            echo "[INFO] existing cluster ca imported as root"
          else
            pki_bao write csfx-pki-root/root/generate/internal common_name="CSFX Root CA" \
              key_type=ec key_bits=256 ttl=87600h max_path_length=1 > /dev/null
            echo "[INFO] root ca generated"
          fi
        fi
        pki_bao patch csfx-pki-root/issuer/default leaf_not_after_behavior=truncate > /dev/null
        pki_bao read -field=certificate csfx-pki-root/cert/ca > /run/csfx-openbao/ca.crt
        ${coreutils}/install -m 0644 /run/csfx-openbao/ca.crt ${paths.clusterCa}

        for purpose in agents services zones tickets; do
          has_issuer "csfx-pki-$purpose" || create_intermediate "$purpose"
        done

        pki_bao write csfx-pki-agents/roles/agent ${leaf} allowed_domains=agents.csfx.invalid allow_subdomains=true \
          allow_bare_domains=false allow_localhost=false allow_ip_sans=false server_flag=false client_flag=true ttl=24h max_ttl=720h > /dev/null
        pki_bao delete csfx-pki-agents/roles/master > /dev/null
        pki_bao write csfx-pki-services/roles/openbao-server ${leaf} allowed_domains=openbao.csfx.invalid allow_bare_domains=true \
          allow_localhost=true allow_ip_sans=true server_flag=true client_flag=true max_ttl=8760h > /dev/null
        pki_bao write csfx-pki-services/roles/etcd-peer ${leaf} allowed_domains=etcd-peer.csfx.invalid allow_bare_domains=true \
          allow_localhost=false allow_ip_sans=true server_flag=true client_flag=true max_ttl=8760h > /dev/null
        pki_bao write csfx-pki-services/roles/client ${leaf} allowed_domains=${clientDomains} \
          allow_bare_domains=true allow_localhost=false allow_ip_sans=false server_flag=false client_flag=true max_ttl=8760h > /dev/null
        pki_bao write csfx-pki-services/roles/gateway ${leaf} allowed_domains=localhost,${zone} allow_subdomains=true \
          allow_bare_domains=true allow_ip_sans=true allow_localhost=true server_flag=true client_flag=false max_ttl=720h > /dev/null
    ${serviceAuthority}
        pki_bao write csfx-pki-zones/roles/zone ${leaf} allowed_domains=${zone} allow_subdomains=true allow_bare_domains=true \
          allow_wildcard_certificates=true allow_localhost=false allow_ip_sans=false server_flag=true client_flag=false max_ttl=2160h > /dev/null
        pki_bao write csfx-pki-tickets/roles/signer ${leaf} allowed_domains=signer.tickets.csfx.invalid allow_bare_domains=true \
          allow_subdomains=false allow_localhost=false allow_ip_sans=false server_flag=false client_flag=true max_ttl=48h > /dev/null

        pki_bao read csfx-ssh/config/ca > /dev/null 2>&1 \
          || pki_bao write csfx-ssh/config/ca generate_signing_key=true key_type=ssh-ed25519 > /dev/null
        pki_bao write csfx-ssh/roles/admin @${sshAdminRole} > /dev/null

        pki_bao policy write csfx-gateway ${gatewayPolicy} > /dev/null
        pki_bao policy write csfx-registry ${registryPolicy} > /dev/null
        pki_bao policy write csfx-node ${nodePolicy} > /dev/null

        for app in gateway registry; do
          pki_bao write "auth/approle/role/csfx-$app" token_policies="csfx-$app" token_ttl=1h token_max_ttl=24h \
            token_bound_cidrs=${boundCidrs} secret_id_bound_cidrs=${boundCidrs} secret_id_num_uses=0 secret_id_ttl=0 > /dev/null
        done
        if [ ! -s ${paths.roleIdFile} ]; then
          pki_bao read -field=role_id auth/approle/role/csfx-gateway/role-id > ${paths.roleIdFile}
          pki_bao write -f -field=secret_id auth/approle/role/csfx-gateway/secret-id > ${paths.secretIdFile}
        fi
        if [ ! -s ${paths.registryRoleIdFile} ]; then
          pki_bao read -field=role_id auth/approle/role/csfx-registry/role-id > ${paths.registryRoleIdFile}
          pki_bao write -f -field=secret_id auth/approle/role/csfx-registry/secret-id > ${paths.registrySecretIdFile}
        fi

        node_names="openbao.csfx.invalid"
        if [ -e ${paths.legacyCaKey} ]; then
          legacy=$(pki_bao operator raft list-peers -format=json | ${jq} -r '[.data.config.servers[].node_id] | join(",")')
          node_names="$node_names,$legacy"
        fi
        pki_bao write auth/cert/certs/csfx-node certificate=@${paths.clusterCa} allowed_common_names="$node_names" \
          token_policies=csfx-node token_ttl=15m token_max_ttl=15m token_bound_cidrs=${boundCidrs} > /dev/null
        pki_bao write auth/approle/role/csfx-master-join token_policies=csfx-node token_ttl=15m token_max_ttl=15m \
          token_bound_cidrs=${boundCidrs} secret_id_bound_cidrs=${boundCidrs} secret_id_num_uses=1 secret_id_ttl=10m > /dev/null
        pki_bao write auth/approle/role/csfx-master-join/role-id role_id=csfx-master-join > /dev/null
        pki_bao delete auth/cert/certs/csfx-master-join > /dev/null

        ip_sans=$(${pkgs.openssl}/bin/openssl x509 -noout -ext subjectAltName -in ${paths.tlsDir}/server.crt 2> /dev/null \
          | ${pkgs.gnugrep}/bin/grep -o 'IP Address:[0-9.]*' | ${coreutils}/cut -d: -f2 | ${coreutils}/paste -sd, -)
        pki_sign openbao-server openbao.csfx.invalid "openbao.csfx.invalid,localhost" "''${ip_sans:-127.0.0.1}" 8760h \
          ${paths.tlsDir}/server.crt ${paths.tlsDir}/server.key
        ${coreutils}/chown csfx-openbao:csfx-openbao ${paths.tlsDir}/server.crt ${paths.tlsDir}/server.key
        for app in ${clientNames}; do
          pki_sign client "$app.csfx.invalid" "$app.csfx.invalid" "" 8760h "/etc/csfx/openbao-$app-client.crt" "/etc/csfx/openbao-$app-client.key"
        done
        publish_bundle

        pki_bao token revoke -self > /dev/null
        trap - EXIT
        ${coreutils}/rm -rf "$session"
        printf '%s' "$marker" > ${paths.markerFile}
        echo "[INFO] openbao pki configured"
        ${pkgs.systemd}/bin/systemctl --no-block restart csfx-openbao.service
        ${pkgs.systemd}/bin/systemctl --no-block try-restart ${serviceUnits}
  '';

  rotateCommand = pkgs.writeShellScriptBin "csfx-pki-rotate" ''
    set -euo pipefail
    umask 077

    ${pkiClient}
    ${rootToken}

    purpose="''${1:-}"
    intermediate_identity "$purpose" > /dev/null || { echo "usage: csfx-pki-rotate agents|services|zones|tickets" >&2; exit 64; }
    root_session csfx-pki-rotate
    trap 'pki_bao token revoke -self > /dev/null 2>&1 || true' EXIT
    create_intermediate "$purpose"
    pki_bao token revoke -self > /dev/null
    trap - EXIT
  '';

  sshSignCommand = pkgs.writeShellScriptBin "csfx-ssh-sign" ''
    set -euo pipefail
    umask 077

    ${pkiClient}
    ${rootToken}

    public_key="''${1:-}"
    agent_id="''${2:-}"
    [ -s "$public_key" ] && [[ "$agent_id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
      || { echo "usage: csfx-ssh-sign <public-key-file> <agent-id>" >&2; exit 64; }
    root_session csfx-ssh-sign
    trap 'pki_bao token revoke -self > /dev/null 2>&1 || true' EXIT
    pki_bao write -field=signed_key csfx-ssh/sign/admin public_key=@"$public_key" \
      valid_principals="node-$agent_id" key_id="break-glass:$agent_id" cert_type=user ttl=15m
    ${pkgs.util-linux}/bin/logger -t csfx-audit "event=ssh.certificate.break_glass agent_id=$agent_id"
    pki_bao token revoke -self > /dev/null
    trap - EXIT
  '';

  sshKeyCommand = { command, path, applicationTest, requirement }: pkgs.writeShellScriptBin command ''
    set -euo pipefail
    umask 077

    ${pkiClient}
    ${rootToken}

    usage() {
      echo "usage: ${command} list | add <name> <hardware-public-key-file> | remove <name>" >&2
      exit 64
    }

    hardware_key() {
      [ -s "$1" ] && [ "$(${pkgs.gnugrep}/bin/grep -c . "$1")" = 1 ] \
        && ${pkgs.openssh}/bin/ssh-keygen -l -f "$1" > /dev/null 2>&1 || return 1
      [ "$(${pkgs.gawk}/bin/awk '{ print $2 }' "$1" | ${coreutils}/base64 -d | ${coreutils}/tail -c ${toString (builtins.stringLength sshSudoApplication)} | ${coreutils}/tr -d '\0')" ${applicationTest} "${sshSudoApplication}" ] || return 1
      ${pkgs.gawk}/bin/awk '$1 ~ /^sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh.com$/ { print $1 " " $2; found = 1 } END { exit !found }' "$1"
    }

    action="''${1:-}"
    name="''${2:-}"
    key=""
    case "$action:$#" in
      list:1) ;;
      add:3) key=$(hardware_key "$3") || { echo "[ERROR] ${requirement} file=$3" >&2; exit 65; } ;;
      remove:2) ;;
      *) usage ;;
    esac
    [ "$action" = list ] || [[ "$name" =~ ^[a-z0-9][a-z0-9._-]{0,31}$ ]] || usage

    root_session ${command}
    trap 'pki_bao token revoke -self > /dev/null 2>&1 || true' EXIT
    current=$(pki_bao read -format=json ${path} 2> /dev/null || true)
    if [ "$action" = list ]; then
      printf '%s' "$current" | ${jq} -r '.data.data // {} | to_entries[] | "\(.key) \(.value)"'
    else
      printf '%s' "$current" | ${jq} -s --arg action "$action" --arg name "$name" --arg key "$key" '
        (.[0].data // {}) as $stored
        | {options: {cas: ($stored.metadata.version // 0)},
           data: (($stored.data // {}) | if $action == "add" then .[$name] = $key else del(.[$name]) end)}' \
        | pki_bao write ${path} - > /dev/null
      ${pkgs.util-linux}/bin/logger -t csfx-audit "event=${command}.$action name=$name"
      echo "[INFO] ssh keys updated command=${command} action=$action name=$name"
    fi
    pki_bao token revoke -self > /dev/null
    trap - EXIT
  '';

  sshKeyCommands = map sshKeyCommand [
    {
      command = "csfx-ssh-approver";
      path = sshApproversPath;
      applicationTest = "!=";
      requirement = "approvals need a single fido hardware public key without the application ${sshSudoApplication}";
    }
    {
      command = "csfx-ssh-sudo-key";
      path = sshSudoKeysPath;
      applicationTest = "=";
      requirement = "sudo needs a single fido hardware public key created with the application ${sshSudoApplication}";
    }
  ];
in
{
  inherit setupScript rotateCommand sshSignCommand sshKeyCommands publishBundle rootToken;
}
