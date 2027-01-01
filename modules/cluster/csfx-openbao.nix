{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-openbao;
  cp = config.services.csfx-cp;
  nodeName = import ../node/node-name.nix pkgs;

  user = "csfx-openbao";
  runDir = "/run/csfx-openbao";
  stateDir = "/var/lib/csfx-data/openbao";
  tlsDir = "${stateDir}/tls";
  auditDir = "/var/log/csfx-openbao";
  agentConfig = "/var/lib/csfx-agent/config.json";
  clusterEnvFile = "/etc/csfx/cluster.env";
  clusterCa = "/etc/csfx/ca.crt";
  legacyCaCert = "/var/lib/csfx-cp/ca.crt";
  legacyCaKey = "/var/lib/csfx-cp/ca.key";
  sealKeyFile = "/etc/csfx/openbao-seal-key";
  sealCredential = "/etc/csfx/openbao-seal-key.cred";
  sealCredentialName = "openbao-seal-key";
  creds = "${pkgs.systemd}/bin/systemd-creds";
  readSealKey = pkgs.writeShellScript "csfx-openbao-seal-key" ''
    exec ${creds} decrypt --name=${sealCredentialName} ${sealCredential} -
  '';
  initFile = "/etc/csfx/openbao-init.json";
  roleIdFile = "/etc/csfx/openbao-role-id";
  secretIdFile = "/etc/csfx/openbao-secret-id";
  registryRoleIdFile = "/etc/csfx/openbao-registry-role-id";
  registrySecretIdFile = "/etc/csfx/openbao-registry-secret-id";
  peersFile = "/etc/csfx/openbao-peers";
  pkiMarkerFile = "/etc/csfx/openbao-pki.applied";
  clientCertificate = app: "/etc/csfx/openbao-${app}-client.crt";
  clientKey = app: "/etc/csfx/openbao-${app}-client.key";
  identities = import ./service-identities.nix;
  clientFiles = lib.concatMapStringsSep " " (identity: "${clientCertificate identity.client} ${clientKey identity.client}") identities;
  restartCases = lib.concatMapStrings
    (identity: ''
      ${identity.client}) ${pkgs.systemd}/bin/systemctl try-restart ${identity.unit}.service ;;
    '')
    identities;
  identityCredentials = identity: [
    "openbao-ca:${clusterCa}"
    "openbao-client-certificate:${clientCertificate identity.client}"
    "openbao-client-key:${clientKey identity.client}"
  ];
  initLockKey = "/csfx/openbao/init";
  patroniMemberPrefix = "/service/csfx/members/";
  etcd = import ../control-plane/etcd-access.nix { inherit pkgs; };
  apiPort = 8200;
  clusterPort = 8201;
  rootGenerationPort = 8202;
  meshCidr = "10.100.0.0/16";
  sealKeyId = "csfx-1";
  renewBeforeSeconds = 2592000;
  zone = lib.attrByPath [ "services" "csfx-ingress" "localZone" ] "csfx.internal" config;

  bao = "${cfg.package}/bin/bao";

  pkiClient = import ./pki-client.nix {
    inherit pkgs bao clusterCa tlsDir peersFile apiPort;
  };

  paths = {
    inherit initFile tlsDir clusterCa legacyCaCert legacyCaKey sealCredential readSealKey roleIdFile secretIdFile
      registryRoleIdFile registrySecretIdFile apiPort rootGenerationPort;
    markerFile = pkiMarkerFile;
    bundleDigestFile = "/etc/csfx/openbao-bundle.sha256";
    generationFile = "/etc/csfx/secrets-generation";
    cpEnv = cp.envFile;
    garageEnv = "/etc/csfx/garage.env";
    cephEnv = "/etc/csfx/ceph.env";
    superuserPasswordFile = "/etc/csfx/patroni-superuser-password";
    replicationPasswordFile = "/etc/csfx/patroni-replication-password";
  };

  pki = import ./openbao-pki.nix {
    inherit pkgs pkiClient zone meshCidr paths;
  };

  secretsRunDir = "csfx-secrets";
  rotation = import ./secrets-rotation.nix {
    inherit pkgs pkiClient paths;
    inherit (pki) rootToken publishBundle;
    inherit (etcd) etcdctl;
    runDir = "/run/${secretsRunDir}";
  };

  meshAddressScript = pkgs.writeShellScript "csfx-openbao-mesh-address" ''
    set -euo pipefail

    ip=""
    if [ -f ${agentConfig} ]; then
      ip=$(${pkgs.jq}/bin/jq -r '.wg_tunnel_ip // empty' ${agentConfig})
    fi
    if [ -n "$ip" ] && ${pkgs.iproute2}/bin/ip -4 addr show dev wgmgmt0 2>/dev/null | ${pkgs.gnugrep}/bin/grep -qF "inet $ip/"; then
      printf '%s' "$ip"
    fi
  '';

  serverNames = "openbao.csfx.invalid,localhost";

  bootstrapCertificate = ''
    cluster_issued() {
      [ -s ${clusterCa} ] && [ -s ${tlsDir}/server.crt ] \
        && ${pkgs.openssl}/bin/openssl verify -no_check_time -CAfile ${clusterCa} -untrusted ${tlsDir}/server.crt \
          ${tlsDir}/server.crt > /dev/null 2>&1 \
        && ${pkgs.openssl}/bin/openssl x509 -checkend 60 -noout -in ${tlsDir}/server.crt > /dev/null 2>&1
    }

    bootstrap_certificate() {
      if [ -s ${tlsDir}/server.crt ] \
        && ${pkgs.openssl}/bin/openssl verify -CAfile ${tlsDir}/server.crt ${tlsDir}/server.crt > /dev/null 2>&1 \
        && ${pkgs.openssl}/bin/openssl x509 -checkend 86400 -noout -in ${tlsDir}/server.crt > /dev/null 2>&1; then
        return 0
      fi
      local ip_entries
      ip_entries=$(printf '%s' "$ip_sans" | ${pkgs.gnused}/bin/sed 's/\([^,]*\)/IP:\1/g')
      ${pkgs.openssl}/bin/openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 \
        -keyout ${tlsDir}/server.key -out ${tlsDir}/server.crt -subj "/CN=openbao.csfx.invalid" \
        -addext "subjectAltName=DNS:openbao.csfx.invalid,DNS:localhost,$ip_entries" \
        -addext "extendedKeyUsage=serverAuth,clientAuth" 2> /dev/null
      echo "[WARN] openbao serves a bootstrap certificate until the cluster pki is configured"
    }
  '';

  sealSealKey = ''
    seal_key() {
      ${creds} encrypt --with-key=auto --tpm2-pcrs= --name=${sealCredentialName} - ${sealCredential}.next
      ${pkgs.coreutils}/bin/mv ${sealCredential}.next ${sealCredential}
    }

    seal_report() {
      if ${creds} has-tpm2 --quiet; then
        echo "[INFO] $1 file=${sealCredential} binding=tpm2"
      else
        echo "[WARN] $1 without a tpm2, only the host key protects it file=${sealCredential} binding=host"
      fi
    }

    if [ -s ${sealKeyFile} ] && [ -s ${sealCredential} ] && [ -e ${stateDir}/raft/raft.db ] \
      && [ "$(${readSealKey})" != "$(${pkgs.coreutils}/bin/cat ${sealKeyFile})" ]; then
      ${pkgs.coreutils}/bin/mv ${sealKeyFile} ${sealKeyFile}.rejected
      echo "[ERROR] plaintext seal key differs from the key of the existing data, keeping the sealed key file=${sealKeyFile}.rejected"
    fi

    if [ -s ${sealKeyFile} ]; then
      seal_key < ${sealKeyFile}
      if [ "$(${readSealKey})" != "$(${pkgs.coreutils}/bin/cat ${sealKeyFile})" ]; then
        echo "[ERROR] sealed seal key does not match the handed over key file=${sealKeyFile}"
        exit 1
      fi
      ${pkgs.coreutils}/bin/shred -u ${sealKeyFile}
      seal_report "seal key sealed"
    elif [ ! -s ${sealCredential} ]; then
      ${pkgs.openssl}/bin/openssl rand -base64 32 | seal_key
      seal_report "seal key generated"
    fi
  '';

  prepareScript = pkgs.writeShellScript "csfx-openbao-prepare" ''
    set -euo pipefail

    umask 077
    window="''${1:-86400}"
    node_name=$(${nodeName})
    mesh_ip=$(${meshAddressScript})
    vip=""
    if [ -f ${clusterEnvFile} ]; then
      vip=$(${pkgs.gnused}/bin/sed -n 's/^CSFX_VIP_ADDRESS=//p' ${clusterEnvFile})
    fi

    if [ -n "$mesh_ip" ]; then
      bind="0.0.0.0"
      advertise="$mesh_ip"
    else
      bind="127.0.0.1"
      advertise="127.0.0.1"
    fi

    ip_sans="127.0.0.1"
    if [ -n "$mesh_ip" ]; then
      ip_sans="$ip_sans,$mesh_ip"
    fi
    if [ -n "$vip" ]; then
      ip_sans="$ip_sans,$vip"
    fi

    ${pkiClient}
    ${bootstrapCertificate}

    ${pkgs.coreutils}/bin/mkdir -p /etc/csfx
    ${sealSealKey}
    for file in ${roleIdFile} ${secretIdFile} ${registryRoleIdFile} ${registrySecretIdFile} ${clientFiles}; do
      [ -e "$file" ] || ${pkgs.coreutils}/bin/install -m 0600 /dev/null "$file"
    done
    if [ ! -s ${clusterCa} ] && [ -s ${legacyCaCert} ]; then
      ${pkgs.coreutils}/bin/install -m 0644 ${legacyCaCert} ${clusterCa}
    fi

    ${pkgs.coreutils}/bin/install -d -m 0700 -o ${user} -g ${user} ${stateDir} ${tlsDir}
    ${pkgs.coreutils}/bin/install -d -m 0700 -o ${user} -g ${user} ${auditDir}

    if [ -s ${clusterCa} ]; then
      if pki_ensure openbao-server openbao.csfx.invalid "${serverNames}" "$ip_sans" 8760h \
        ${tlsDir}/server.crt ${tlsDir}/server.key "$window"; then
        :
      elif [ $? -eq 2 ]; then
        echo "[WARN] openbao server certificate could not be renewed"
      fi
    fi
    if cluster_issued; then
      ${pkgs.coreutils}/bin/install -m 0644 ${clusterCa} ${tlsDir}/ca.crt
    else
      bootstrap_certificate
      ${pkgs.coreutils}/bin/install -m 0644 ${tlsDir}/server.crt ${tlsDir}/ca.crt
    fi
    ${pkgs.coreutils}/bin/chown ${user}:${user} ${tlsDir}/server.crt ${tlsDir}/server.key ${tlsDir}/ca.crt

    ${pkgs.coreutils}/bin/install -m 0400 -o ${user} -g ${user} /dev/null ${runDir}/seal-key
    ${readSealKey} | ${pkgs.coreutils}/bin/base64 -d > ${runDir}/seal-key

    peers=""
    if [ ! -e ${stateDir}/raft/raft.db ]; then
      peers=$(${etcd.etcdctl} get "${patroniMemberPrefix}" --prefix --print-value-only 2>/dev/null \
        | ${pkgs.jq}/bin/jq -r 'select(.conn_url != null) | .conn_url | sub("^postgres://"; "") | sub(":.*$"; "")' 2>/dev/null \
        | ${pkgs.coreutils}/bin/sort -u | ${pkgs.gnugrep}/bin/grep -vxF "$advertise" || true)
    fi

    staging=$(${pkgs.coreutils}/bin/mktemp)
    {
      cat <<EOF
    ui = false
    log_format = "json"
    api_addr = "https://$advertise:${toString apiPort}"
    cluster_addr = "https://$advertise:${toString clusterPort}"

    storage "raft" {
      path = "${stateDir}"
      node_id = "$node_name"
    }

    listener "tcp" {
      address = "$bind:${toString apiPort}"
      cluster_address = "$bind:${toString clusterPort}"
      tls_cert_file = "${tlsDir}/server.crt"
      tls_key_file = "${tlsDir}/server.key"
      tls_client_ca_file = "${tlsDir}/ca.crt"
      tls_require_and_verify_client_cert = true
      tls_min_version = "tls13"
    }

    listener "tcp" {
      address = "127.0.0.1:${toString rootGenerationPort}"
      tls_cert_file = "${tlsDir}/server.crt"
      tls_key_file = "${tlsDir}/server.key"
      tls_client_ca_file = "${tlsDir}/ca.crt"
      tls_require_and_verify_client_cert = true
      tls_min_version = "tls13"
      disable_unauthed_generate_root_endpoints = false
    }

    seal "static" {
      current_key_id = "${sealKeyId}"
      current_key = "file://${runDir}/seal-key"
    }

    audit "file" "csfx" {
      description = "csfx audit log"
      options {
        file_path = "${auditDir}/audit.log"
        mode = "0600"
      }
    }
    EOF
      for peer in $peers; do
        cat <<EOF

    retry_join {
      leader_api_addr = "https://$peer:${toString apiPort}"
      leader_ca_cert_file = "${tlsDir}/ca.crt"
      leader_client_cert_file = "${tlsDir}/server.crt"
      leader_client_key_file = "${tlsDir}/server.key"
      leader_tls_servername = "openbao.csfx.invalid"
    }
    EOF
      done
    } > "$staging"
    ${pkgs.coreutils}/bin/install -m 0640 -o root -g ${user} "$staging" ${runDir}/config.hcl
    ${pkgs.coreutils}/bin/rm -f "$staging"
  '';

  reconcileScript = pkgs.writeShellScript "csfx-openbao-reconcile" ''
        set -euo pipefail

        if ! ${pkgs.systemd}/bin/systemctl is-active --quiet csfx-openbao.service; then
          exit 0
        fi

        umask 077
        ${pkiClient}
        ${pki.publishBundle}

        fingerprint() {
          ${pkgs.coreutils}/bin/sha256sum ${runDir}/config.hcl ${tlsDir}/server.crt | ${pkgs.coreutils}/bin/sha256sum
        }

        before=$(fingerprint)
        ${prepareScript} ${toString renewBeforeSeconds}
        pki_retire ${legacyCaKey} ${tlsDir}/server.crt ${legacyCaCert} /etc/csfx/openbao-client.crt /etc/csfx/openbao-client.key \
          /etc/csfx/openbao-client.crt.sans
        for app in ${lib.concatMapStringsSep " " (identity: identity.client) identities}; do
          if pki_ensure client "$app.csfx.invalid" "$app.csfx.invalid" "" 8760h \
            "/etc/csfx/openbao-$app-client.crt" "/etc/csfx/openbao-$app-client.key" ${toString renewBeforeSeconds}; then
            case "$app" in
    ${restartCases}        esac
          elif [ $? -eq 2 ]; then
            echo "[WARN] openbao client certificate could not be renewed app=$app"
          fi
        done
        setup_outdated() {
          [ "$(${pkgs.coreutils}/bin/cat ${pkiMarkerFile} 2> /dev/null)" != "${baseNameOf pki.setupScript}" ]
        }

        if [ -s ${initFile} ] && { setup_outdated || bundle_changed; }; then
          echo "[INFO] cluster pki or bundle outdated action=setup"
          ${pkgs.systemd}/bin/systemctl restart --no-block csfx-openbao-init.service
        fi
        if [ "$before" != "$(fingerprint)" ]; then
          echo "[INFO] openbao configuration changed action=restart"
          ${pkgs.systemd}/bin/systemctl restart csfx-openbao.service
        fi
  '';

  initScript = pkgs.writeShellScript "csfx-openbao-init" ''
    set -euo pipefail

    export BAO_ADDR="https://127.0.0.1:${toString apiPort}"
    export BAO_CACERT="${tlsDir}/ca.crt"
    export BAO_CLIENT_CERT="${tlsDir}/server.crt"
    export BAO_CLIENT_KEY="${tlsDir}/server.key"
    if ${pkgs.openssl}/bin/openssl x509 -noout -ext subjectAltName -in ${tlsDir}/server.crt 2> /dev/null \
      | ${pkgs.gnugrep}/bin/grep 'DNS:openbao.csfx.invalid' > /dev/null; then
      export BAO_TLS_SERVER_NAME="openbao.csfx.invalid"
    fi
    umask 077
    node_name=$(${nodeName})

    status() {
      ${bao} status -format=json 2>/dev/null || true
    }

    initialized() {
      [ "$(status | ${pkgs.jq}/bin/jq -r '.initialized // false')" = "true" ]
    }

    wait_until() {
      for _ in $(${pkgs.coreutils}/bin/seq 1 "$1"); do
        if "$2"; then
          return 0
        fi
        ${pkgs.coreutils}/bin/sleep 2
      done
      return 1
    }

    reachable() {
      [ -n "$(status)" ]
    }

    wait_until 60 reachable

    if ! initialized; then
      outcome=$(printf 'create("${initLockKey}") = "0"\n\nput ${initLockKey} "'"$node_name"'"\n\n\n' \
        | ${etcd.etcdctl} txn | ${pkgs.gnused}/bin/sed -n 1p)
      holder=$(${etcd.etcdctl} get ${initLockKey} --print-value-only)
      if [ "$outcome" != "SUCCESS" ] && [ "$holder" != "$node_name" ]; then
        echo "[INFO] openbao initialized by another master action=join holder=$holder"
        wait_until 300 initialized
        exit 0
      fi
      ${bao} operator init -recovery-shares=5 -recovery-threshold=3 -format=json > ${initFile}.next
      ${pkgs.coreutils}/bin/mv ${initFile}.next ${initFile}
      echo "[INFO] openbao initialized recovery_shares=5 recovery_threshold=3"
    fi

    wait_until 60 initialized
    exec ${pki.setupScript}
  '';
in
{
  imports = [ ./vault-principals.nix ];

  options.services.csfx-openbao = {
    enable = lib.mkEnableOption "highly available OpenBao secrets service (raft over the management mesh, static auto-unseal, mutual tls)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.openbao;
      description = "OpenBao package providing the bao binary";
    };

    serviceCredentials = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = lib.listToAttrs (map
        (identity: lib.nameValuePair identity.unit (identityCredentials identity
          ++ lib.optionals (identity.client == "gateway") [
          "openbao-role-id:${roleIdFile}"
          "openbao-secret-id:${secretIdFile}"
        ]
          ++ lib.optionals (identity.client == "registry") [
          "openbao-role-id:${registryRoleIdFile}"
          "openbao-secret-id:${registrySecretIdFile}"
        ]))
        identities);
      readOnly = true;
      internal = true;
      description = "OpenBao credentials per control plane unit, used to obtain its service certificate";
    };

    drainMarker = lib.mkOption {
      type = lib.types.str;
      default = rotation.drainMarker;
      readOnly = true;
      internal = true;
      description = "While this file exists the node applies rotated secrets and gives up the floating address";
    };

    pkiClient = lib.mkOption {
      type = lib.types.str;
      default = pkiClient;
      readOnly = true;
      internal = true;
      description = "Shell functions that log in with a node identity and request certificates from the services authority";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = !(lib.hasSuffix "csfx.invalid" zone);
      message = "the local zone must not end in csfx.invalid, that suffix names internal pki identities";
    }];

    users = {
      groups.${user} = { };
      users.${user} = {
        isSystemUser = true;
        group = user;
      };
    };

    networking.firewall.interfaces.wgmgmt0.allowedTCPPorts = [ apiPort clusterPort ];

    environment.systemPackages = [ pki.rotateCommand pki.sshSignCommand rotation.rotateCommand ] ++ pki.sshKeyCommands;

    systemd = {
      services = {
        csfx-openbao = {
          description = "CSFX OpenBao secrets service";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" "csfx-mount-data.service" "etcd.service" ];
          wants = [ "network-online.target" ];
          requires = [ "csfx-mount-data.service" ];
          path = [ pkgs.bash ];
          unitConfig.ConditionPathExists = cp.controlPlaneConditions;
          serviceConfig = {
            User = user;
            Group = user;
            RuntimeDirectory = "csfx-openbao";
            RuntimeDirectoryMode = "0750";
            ExecStartPre = "+${prepareScript}";
            ExecStart = "${bao} server -config=${runDir}/config.hcl";
            Restart = "on-failure";
            RestartSec = "5s";
            LimitCORE = 0;
            AmbientCapabilities = [ "CAP_IPC_LOCK" ];
            CapabilityBoundingSet = [ "CAP_IPC_LOCK" ];
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ReadWritePaths = [ "-${stateDir}" "-${auditDir}" ];
          };
        };

        csfx-openbao-init = {
          description = "CSFX OpenBao initialization and cluster pki";
          wantedBy = [ "multi-user.target" ];
          path = [ pkgs.bash ];
          environment.HOME = runDir;
          after = [ "csfx-openbao.service" ];
          requires = [ "csfx-openbao.service" ];
          unitConfig = {
            ConditionPathExists = cp.controlPlaneConditions;
            StartLimitIntervalSec = 0;
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "15s";
            TimeoutStartSec = "15min";
            ExecStart = initScript;
          };
        };

        csfx-openbao-reconcile = {
          description = "CSFX OpenBao configuration reconciliation";
          after = [ "csfx-openbao-init.service" ];
          path = [ pkgs.bash ];
          environment.HOME = runDir;
          unitConfig.ConditionPathExists = cp.controlPlaneConditions;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = reconcileScript;
          };
        };

        csfx-secrets-sync = {
          description = "CSFX cluster secret rotation on this master";
          after = [ "csfx-openbao-init.service" ];
          restartIfChanged = false;
          environment.HOME = runDir;
          unitConfig.ConditionPathExists = cp.controlPlaneConditions;
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = secretsRunDir;
            RuntimeDirectoryMode = "0700";
            ExecStart = rotation.syncScript;
          };
        };
      };

      timers = {
        csfx-openbao-reconcile = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "60s";
            OnUnitActiveSec = "30s";
          };
        };

        csfx-secrets-sync = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "90s";
            OnUnitInactiveSec = "15s";
          };
        };
      };

      targets.csfx-cp.wants = [ "csfx-openbao.service" "csfx-openbao-init.service" ];
    };
  };
}
