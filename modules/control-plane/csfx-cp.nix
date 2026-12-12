{ config, lib, pkgs, versions, ... }:

let
  cfg = config.services.csfx-cp;
  v = versions.csfx;
  cp = v.controlPlane;

  arch = if pkgs.stdenv.hostPlatform.system == "aarch64-linux" then "arm64" else "amd64";

  mkBin = name: entry:
    pkgs.stdenv.mkDerivation {
      pname = name;
      inherit (v) version;
      src = pkgs.fetchurl {
        inherit (entry.${arch}) url sha256;
      };
      dontUnpack = true;
      installPhase = ''
        install -Dm755 $src $out/bin/${name}
      '';
    };

  migrateBin = mkBin "csfx-migrate" cp.migrate;
  gatewayBin = mkBin "api-gateway" cp."api-gateway";
  registryBin = mkBin "registry" cp.registry;
  schedulerBin = mkBin "scheduler" cp.scheduler;
  volumeManagerBin = mkBin "volume-manager" cp."volume-manager";
  failoverBin = mkBin "failover-controller" cp."failover-controller";
  sdnBin = mkBin "sdn-controller" cp."sdn-controller";
  hasObjectStorage = cp ? "object-storage";
  objectStorageBin = if hasObjectStorage then mkBin "object-storage" cp."object-storage" else null;
  hasSiteBuilder = cp ? "site-builder";
  siteBuilderBin = if hasSiteBuilder then mkBin "site-builder" cp."site-builder" else null;
  hasUpdater = cp ? "csfx-updater";
  updaterBin = if hasUpdater then mkBin "csfx-updater" cp."csfx-updater" else null;
  updaterRun = import ../update/update-run.nix { inherit pkgs; updater = updaterBin; };

  setupCodeFile = "/run/csfx/setup-code";

  setupCodeScript = pkgs.writeShellScript "csfx-setup-code" ''
    set -euo pipefail

    if [ -s ${setupCodeFile} ]; then
      exit 0
    fi

    RAW=$(${pkgs.openssl}/bin/openssl rand -base64 48 | ${pkgs.coreutils}/bin/tr -dc 'A-HJ-NP-Z2-9' | ${pkgs.coreutils}/bin/cut -c1-8)
    printf '%s-%s\n' "''${RAW:0:4}" "''${RAW:4:4}" > ${setupCodeFile}
    chmod 0600 ${setupCodeFile}
    echo "[INFO] setup code generated file=${setupCodeFile}"
  '';

  joinRequestFile = "/var/lib/private/csfx-cp/join-request";

  clusterModuleEnabled = lib.attrByPath [ "services" "csfx-cluster" "enable" ] false config;

  joinApplyScript = pkgs.writeShellScript "csfx-join-apply" ''
    set -euo pipefail

    join_string=$(${pkgs.coreutils}/bin/cat ${joinRequestFile})
    ${pkgs.coreutils}/bin/rm -f ${joinRequestFile}

    if ! printf '%s' "$join_string" | ${pkgs.gnugrep}/bin/grep -Eq '^csfx-join\.[A-Za-z0-9.:-]+#csfx-bootstrap\.[a-f0-9]+#[a-f0-9]+(#(worker|master))?$'; then
      echo "[ERROR] malformed join request"
      exit 65
    fi

    case "$join_string" in
      *'#master')
        ${if clusterModuleEnabled then "" else ''
        echo "[ERROR] master join requires services.csfx-cluster.enable"
        exit 78
        ''}
        marker=${cfg.masterJoinPendingMarker}
        ;;
      *) marker=${cfg.workerMarker} ;;
    esac

    umask 0077
    ${pkgs.coreutils}/bin/mkdir -p /etc/csfx
    printf 'CSFX_JOIN=%s\n' "$join_string" > /etc/csfx/agent-join.env
    : > "$marker"
    echo "[INFO] join request applied marker=$marker"
    exec ${pkgs.systemd}/bin/systemctl reboot
  '';

  hasFrontend = v ? "frontend";
  frontendAssets =
    if hasFrontend then
      pkgs.stdenv.mkDerivation
        {
          pname = "csfx-frontend";
          inherit (v) version;
          src = pkgs.fetchurl {
            inherit (v.frontend) url sha256;
          };
          dontUnpack = true;
          installPhase = ''
            mkdir -p $out
            tar -xzf $src -C $out
          '';
        } else null;

  controlPlaneOnly.ConditionPathExists = cfg.controlPlaneConditions;

  siteEnvFile = "/run/csfx-site/site.env";
  clusterEnvPath = "/etc/csfx/cluster.env";
  siteBuilderPort = 8007;
  hasDashboard = cfg.dashboard.assets != null;
  dashboardPort = 3000;
  dashboardUrl = "http://127.0.0.1:${toString dashboardPort}";
  dashboardLauncher = pkgs.writeShellScript "csfx-dashboard" ''
    export NODE_EXTRA_CA_CERTS="$CREDENTIALS_DIRECTORY/ca.crt"
    exec ${pkgs.nodejs}/bin/node ${cfg.dashboard.assets}
  '';
  siteEdgePort = 8010;
  siteRegistryPort = 5060;
  mirrorPort = 5050;

  advertiseInterface = lib.attrByPath [ "services" "csfx-agent" "advertiseInterface" ] null config;

  primaryAddressScript = pkgs.writeShellScript "csfx-primary-address" ''
    set -euo pipefail

    interface=${lib.escapeShellArg (toString advertiseInterface)}
    attempts=60

    lookup() {
      if [ -n "$interface" ]; then
        ${pkgs.iproute2}/bin/ip -4 -o addr show dev "$interface" scope global 2>/dev/null \
          | ${pkgs.gawk}/bin/awk '{split($4, address, "/"); print address[1]; exit}' || true
      else
        ${pkgs.iproute2}/bin/ip -4 route get 1.1.1.1 2>/dev/null \
          | ${pkgs.gawk}/bin/awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i + 1); exit}}' || true
      fi
    }

    ip=$(lookup)
    while [ -z "$ip" ] && [ "$attempts" -gt 1 ]; do
      attempts=$((attempts - 1))
      sleep 1
      ip=$(lookup)
    done

    if [ -z "$ip" ]; then
      echo "[ERROR] could not determine the node ipv4 address" >&2
      exit 1
    fi

    printf '%s' "$ip"
  '';

  siteEnvScript = pkgs.writeShellScript "csfx-site-env" ''
    set -euo pipefail

    ip=$(${primaryAddressScript})
    edge_host="''${CSFX_VIP_ADDRESS:-$ip}"

    cat > ${siteEnvFile} <<EOF
    CSFX_SITE_BUILDER_IMAGE=${versions.siteBuilderImage}
    CSFX_SITE_CALLBACK_URL=http://$ip:${toString siteBuilderPort}
    CSFX_SITE_REGISTRY=$ip:${toString siteRegistryPort}
    CSFX_REGISTRY_MIRROR=$ip:${toString mirrorPort}
    CSFX_SITE_EDGE_URL=http://$edge_host:${toString siteEdgePort}
    EOF

    echo "[INFO] site environment written ip=$ip edge_host=$edge_host"
  '';

  clusterCaCredential = "ca.crt:/etc/csfx/ca.crt";

  commonEnv = {
    DATABASE_URL = cfg.dbUrl;
    ETCD_ENDPOINTS = cfg.etcdEndpoints;
  };

  cephEnabled = cfg.ceph.monHosts != "";

  cephEnv = lib.optionalAttrs cephEnabled ({
    CEPH_MON_HOSTS = cfg.ceph.monHosts;
    CEPH_CLIENT_NAME = cfg.ceph.clientName;
  } // lib.optionalAttrs (cfg.ceph.keyringPath != null) {
    CEPH_KEYRING = "%d/ceph.keyring";
  });

  cephServiceConfig = lib.optionalAttrs (cephEnabled && cfg.ceph.keyringPath != null) {
    LoadCredential = "ceph.keyring:${toString cfg.ceph.keyringPath}";
  };

  # Denylist: every new secret in cp.env must be listed here, otherwise it reaches every control plane service.
  secretKeys = [
    "DATABASE_URL"
    "DATABASE_DIRECT_URL"
    "JWT_SECRET"
    "CSFX_SECRET_KEY"
    "GARAGE_ADMIN_TOKEN"
    "OBJECT_STORAGE_ENCRYPTION_KEY"
    "CSFX_ENV_ENCRYPTION_KEY"
    "CSFX_SITE_SECRET"
    "CSFX_INTERNAL_TOKEN"
  ];

  scopedEnvDir = "/run/csfx-env";

  scopedEnvScript = pkgs.writeShellScript "csfx-scoped-env" ''
    set -euo pipefail

    target=${scopedEnvDir}/$1.env
    umask 0077
    ${pkgs.coreutils}/bin/mkdir -p ${scopedEnvDir}
    ${pkgs.gnugrep}/bin/grep -Ev "^($2)=" ${cfg.envFile} > "$target.tmp" || [ $? -eq 1 ]
    ${pkgs.coreutils}/bin/mv "$target.tmp" "$target"
  '';

  scopedEnv = name: secrets: {
    ExecStartPre = [ "+${scopedEnvScript} ${name} '${lib.concatStringsSep "|" (lib.subtractLists secrets secretKeys)}'" ];
    EnvironmentFile = [ "-${scopedEnvDir}/${name}.env" ];
  };

  hardening = {
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    CapabilityBoundingSet = "";
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    LockPersonality = true;
    RestrictSUIDSGID = true;
  };

  mkService = { name, description, bin, binName, secrets, extraEnv ? { }, after ? [ ], requires ? [ ], wants ? [ ], listenAddr ? "127.0.0.1", clusterCa ? true, stateDirectory ? null, envFiles ? [ ], preStart ? [ ], extraServiceConfig ? { }, path ? [ ] }:
    let scoped = scopedEnv name secrets; in {
      inherit description path;
      after = [ "network.target" "etcd.service" "csfx-migrate.service" ] ++ after;
      requires = [ "csfx-migrate.service" ] ++ requires;
      inherit wants;
      wantedBy = [ "multi-user.target" ];
      unitConfig = controlPlaneOnly;
      serviceConfig = hardening // {
        ExecStart = "${bin}/bin/${binName}";
        ExecStartPre = scoped.ExecStartPre ++ preStart;
        EnvironmentFile = scoped.EnvironmentFile ++ envFiles;
        Restart = "on-failure";
        RestartSec = "5s";
        DynamicUser = true;
      } // lib.optionalAttrs (stateDirectory != null) {
        StateDirectory = stateDirectory;
      } // extraServiceConfig // {
        LoadCredential = lib.optional clusterCa clusterCaCredential ++ lib.toList (extraServiceConfig.LoadCredential or [ ]);
      };
      environment = commonEnv // lib.optionalAttrs clusterCa { CSFX_CA_CERT_PATH = "%d/ca.crt"; } // extraEnv // { LISTEN_ADDR = listenAddr; };
    };

  statusScript = pkgs.writeShellScriptBin "csfx-status" ''
    set -euo pipefail

    CYAN='\033[0;36m'
    GREEN='\033[0;32m'
    RED='\033[0;31m'
    YELLOW='\033[0;33m'
    RESET='\033[0m'
    BOLD='\033[1m'

    services=(
      "patroni:5432:PostgreSQL HA"
      "etcd:2379:etcd"
      "csfx-openbao:8200:OpenBao"
      "csfx-db-init::DB Init"
      "csfx-migrate::DB Migration"
      "csfx-api-gateway:8000:API Gateway"
      "csfx-dashboard:3000:Dashboard"
      "csfx-registry:8001:Registry"
      "csfx-scheduler:8002:Scheduler"
      "csfx-volume-manager:8003:Volume Manager"
      "csfx-failover-controller:8004:Failover Controller"
      "csfx-sdn-controller:8005:SDN Controller"
      "csfx-object-storage:8006:Object Storage"
      "csfx-site-builder:8007:Site Builder"
      "csfx-site-registry:5060:Site Registry"
      "csfx-agent::Agent"
      "csfx-updater::Updater"
    )

    printf "\n''${BOLD}''${CYAN}CSFX Control Plane — $(hostname)''${RESET}\n"
    printf "%-30s %-12s %-8s %s\n" "SERVICE" "STATUS" "PORT" "UPTIME"
    printf '%0.s─' {1..70}; printf '\n'

    for entry in "''${services[@]}"; do
      IFS=':' read -r svc port label <<< "$entry"

      raw=$(${pkgs.systemd}/bin/systemctl show "$svc" --property=ActiveState,SubState,ExecMainStartTimestamp 2>/dev/null || true)
      active=$(echo "$raw" | grep '^ActiveState=' | cut -d= -f2)
      sub=$(echo "$raw" | grep '^SubState=' | cut -d= -f2)
      ts=$(echo "$raw" | grep '^ExecMainStartTimestamp=' | cut -d= -f2-)

      if [ -z "$active" ]; then
        status_str="''${RED}not-found''${RESET}"
        uptime_str="-"
      elif [ "$active" = "active" ] && [ "$sub" = "running" ]; then
        status_str="''${GREEN}active''${RESET}"
        if [ -n "$ts" ] && [ "$ts" != "n/a" ]; then
          start_epoch=$(date -d "$ts" +%s 2>/dev/null || echo 0)
          now_epoch=$(date +%s)
          diff=$((now_epoch - start_epoch))
          h=$((diff / 3600)); m=$(((diff % 3600) / 60)); s=$((diff % 60))
          uptime_str=$(printf "%dh%02dm%02ds" $h $m $s)
        else
          uptime_str="-"
        fi
      elif [ "$active" = "active" ] && [ "$sub" = "exited" ]; then
        status_str="''${GREEN}done''${RESET}"
        uptime_str="-"
      elif [ "$active" = "activating" ]; then
        status_str="''${YELLOW}starting''${RESET}"
        uptime_str="-"
      elif [ "$active" = "failed" ]; then
        status_str="''${RED}failed''${RESET}"
        uptime_str="-"
      else
        status_str="''${YELLOW}$active/$sub''${RESET}"
        uptime_str="-"
      fi

      port_str="''${port:-  -  }"
      printf "%-30s %-22b %-8s %s\n" "$label ($svc)" "$status_str" "$port_str" "$uptime_str"
    done

    printf '%0.s─' {1..70}; printf '\n'
    printf "etcd: "
    if ${pkgs.curl}/bin/curl -sf http://localhost:2379/health > /dev/null 2>&1; then
      printf "''${GREEN}healthy''${RESET}\n"
    else
      printf "''${RED}unreachable''${RESET}\n"
    fi
    printf "api-gateway: "
    if ${pkgs.curl}/bin/curl -sfk https://localhost:8000/api/public-key > /dev/null 2>&1; then
      printf "''${GREEN}healthy''${RESET}\n"
    else
      printf "''${RED}unreachable''${RESET}\n"
    fi
    printf '\n'
  '';
in
{
  options.services.csfx-cp = {
    enable = lib.mkEnableOption "CSFX control plane";

    dbUrl = lib.mkOption {
      type = lib.types.str;
      description = "PostgreSQL connection URL";
    };

    dashboard.assets = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = frontendAssets;
      defaultText = lib.literalExpression "the pinned frontend release, null when none is pinned";
      description = "Directory with the built dashboard server, run by the csfx-dashboard unit and reached through the api gateway. Null runs no dashboard and leaves the gateway without a frontend.";
    };

    etcdEndpoints = lib.mkOption {
      type = lib.types.str;
      default = "http://localhost:2379";
    };

    envFile = lib.mkOption {
      type = lib.types.path;
      default = "/etc/csfx/cp.env";
      description = "Path to environment file with secrets";
    };

    schedulerStrategy = lib.mkOption {
      type = lib.types.enum [ "spread" "binpack" ];
      default = "spread";
      description = "Workload placement strategy. spread balances load across nodes, binpack fills nodes densely.";
    };

    ceph = {
      monHosts = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "10.0.0.11:6789,10.0.0.12:6789,10.0.0.13:6789";
        description = "Comma separated Ceph monitors, empty disables Ceph volumes";
      };

      clientName = lib.mkOption {
        type = lib.types.str;
        default = "admin";
        description = "Ceph client name without the client. prefix";
      };

      keyringPath = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Keyring file handed to the volume manager as a service credential";
      };
    };

    ssh = {
      approvalRequired = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Hold every admin SSH certificate until a second admin approves it. Needs at least two admins with system management permission";
      };
      hardwareKeyRequired = lib.mkOption {
        type = lib.types.bool;
        default = lib.attrByPath [ "services" "csfx-agent" "sshHardwareKeyRequired" ] false config;
        defaultText = lib.literalExpression "config.services.csfx-agent.sshHardwareKeyRequired";
        description = "Sign only FIDO hardware-backed SSH keys (sk-ssh-ed25519, sk-ecdsa-sha2-nistp256) for admin SSH certificates";
      };
    };

    workerMarker = lib.mkOption {
      type = lib.types.str;
      default = "/etc/csfx/worker";
      readOnly = true;
      description = "When this file exists the node runs only the agent and skips every control plane unit";
    };

    masterJoinPendingMarker = lib.mkOption {
      type = lib.types.str;
      default = "/etc/csfx/master-join-pending";
      readOnly = true;
      description = "While this file exists a joining master holds back every control plane unit until the join bundle is applied";
    };

    controlPlaneConditions = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "!${cfg.workerMarker}" "!${cfg.masterJoinPendingMarker}" ];
      readOnly = true;
      internal = true;
      description = "ConditionPathExists entries every control plane unit shares";
    };

    gatewayPackage = lib.mkOption {
      type = lib.types.package;
      default = gatewayBin;
      readOnly = true;
      internal = true;
      description = "API gateway package, shared with the console recovery helper";
    };

    updater = {
      releaseBaseUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://github.com/CSFX-cloud/CSFX-Infra/releases";
        description = "Release channel base URL serving manifests and bundles";
      };

      pollIntervalSecs = lib.mkOption {
        type = lib.types.int;
        default = 120;
      };
    };

    updaterPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = updaterBin;
      readOnly = true;
      internal = true;
      description = "csfx-updater package, shared with the worker update units";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = lib.attrByPath [ "services" "csfx-openbao" "enable" ] false config;
      message = "services.csfx-cp requires services.csfx-openbao, it holds the cluster pki";
    }];

    networking.firewall.allowedTCPPorts = lib.mkIf hasSiteBuilder [ siteBuilderPort siteEdgePort ];

    services = {
      patroni = {
        enable = true;
        scope = "csfx";
        name = config.networking.hostName;
        nodeIp = "127.0.0.1";
        postgresqlPackage = pkgs.postgresql_16;

        settings = {
          etcd3.hosts = [ "127.0.0.1:2379" ];
          bootstrap = {
            dcs = {
              ttl = 30;
              loop_wait = 10;
              retry_timeout = 10;
              maximum_lag_on_failover = 1048576;
              postgresql.parameters.max_connections = 300;
            };
            initdb = [
              { encoding = "UTF8"; }
              "data-checksums"
            ];
            pg_hba = [
              "local all all trust"
              "host replication replicator 127.0.0.1/32 md5"
              "host all all 127.0.0.1/32 md5"
            ];
          };
          postgresql.authentication = {
            replication.username = "replicator";
            superuser.username = "postgres";
          };
        };

        environmentFiles = {
          PATRONI_SUPERUSER_PASSWORD = "/etc/csfx/patroni-superuser-password";
          PATRONI_REPLICATION_PASSWORD = "/etc/csfx/patroni-replication-password";
        };
      };

      etcd = {
        enable = true;
        listenClientUrls = [ "http://127.0.0.1:2379" ];
        advertiseClientUrls = [ "http://127.0.0.1:2379" ];
        extraConf = {
          AUTO_COMPACTION_MODE = "revision";
          AUTO_COMPACTION_RETENTION = "1000";
          QUOTA_BACKEND_BYTES = "2147483648";
        };
      };
    };

    systemd = {
      services = {
        etcd.unitConfig = controlPlaneOnly;

        patroni = {
          after = [ "etcd.service" "network-online.target" ];
          wants = [ "network-online.target" ];
          requires = [ "etcd.service" ];
          unitConfig = controlPlaneOnly;
        };

        csfx-db-init = {
          description = "CSFX database user and schema init";
          after = [ "network.target" "patroni.service" ];
          requires = [ "patroni.service" ];
          wantedBy = [ "multi-user.target" ];
          unitConfig = controlPlaneOnly // { StartLimitIntervalSec = 0; };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "5s";
            TimeoutStartSec = "infinity";
            User = "root";
            EnvironmentFile = cfg.envFile;
            ExecStart = pkgs.writeShellScript "csfx-db-init" ''
              set -euo pipefail

              PSQL="${pkgs.postgresql_16}/bin/psql"
              PGPASSWORD=$(cat /etc/csfx/patroni-superuser-password)
              export PGPASSWORD

              until [ "$("$PSQL" -U postgres -h 127.0.0.1 -tAc "SELECT NOT pg_is_in_recovery()" postgres 2>/dev/null)" = "t" ]; do
                sleep 2
              done

              DB_PASS=$(echo "$DATABASE_URL" | sed 's|.*://[^:]*:\([^@]*\)@.*|\1|')

              init_database() {
                "$PSQL" -v ON_ERROR_STOP=1 -U postgres -h 127.0.0.1 postgres <<SQL || return 1
              DO \$\$
              BEGIN
                IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'csfx') THEN
                  CREATE ROLE csfx WITH LOGIN PASSWORD '$DB_PASS' CREATEDB;
                ELSE
                  ALTER ROLE csfx WITH PASSWORD '$DB_PASS';
                END IF;
              END
              \$\$;
              SELECT 'CREATE DATABASE csfx OWNER csfx' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'csfx')\gexec
              SQL

                "$PSQL" -v ON_ERROR_STOP=1 -U postgres -h 127.0.0.1 csfx <<SQL
              GRANT ALL ON SCHEMA public TO csfx;
              ALTER SCHEMA public OWNER TO csfx;
              SQL
              }

              until init_database; do
                sleep 2
              done
            '';
          };
          environment = { DATABASE_URL = cfg.dbUrl; };
        };

        csfx-join-apply = {
          description = "CSFX apply web join request";
          unitConfig = controlPlaneOnly;
          serviceConfig = {
            Type = "oneshot";
            User = "root";
            ExecStart = joinApplyScript;
          };
        };

        csfx-setup-code = {
          description = "CSFX first-install setup code";
          wantedBy = [ "multi-user.target" ];
          unitConfig = controlPlaneOnly;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = "root";
            RuntimeDirectory = "csfx";
            RuntimeDirectoryPreserve = true;
            UMask = "0077";
            ExecStart = setupCodeScript;
          };
        };

        csfx-migrate = {
          description = "CSFX database migration";
          after = [ "network.target" "csfx-db-init.service" ];
          requires = [ "csfx-db-init.service" ];
          wantedBy = [ "multi-user.target" ];
          unitConfig = controlPlaneOnly // { StartLimitIntervalSec = 0; };
          serviceConfig = hardening // scopedEnv "csfx-migrate" [ "DATABASE_URL" "DATABASE_DIRECT_URL" ] // {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "5s";
            ExecStart = "${migrateBin}/bin/csfx-migrate";
            DynamicUser = true;
          };
          environment = commonEnv;
        };

        csfx-api-gateway = mkService {
          name = "csfx-api-gateway";
          description = "CSFX API Gateway";
          bin = gatewayBin;
          binName = "api-gateway";
          secrets = [ "DATABASE_URL" "JWT_SECRET" "CSFX_SECRET_KEY" "GARAGE_ADMIN_TOKEN" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" "CSFX_SITE_SECRET" "CSFX_INTERNAL_TOKEN" ];
          listenAddr = "0.0.0.0";
          stateDirectory = "csfx-cp";
          path = [ pkgs.postgresql_16 ];
          after = [ "csfx-registry.service" "csfx-setup-code.service" "csfx-site-env.service" ];
          requires = [ "csfx-registry.service" "csfx-setup-code.service" ];
          wants = lib.optional hasSiteBuilder "csfx-site-env.service";
          envFiles = lib.optional hasSiteBuilder "-${siteEnvFile}";
          extraServiceConfig.LoadCredential = [ "setup-code:${setupCodeFile}" ];
          extraEnv = {
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            VOLUME_MANAGER_URL = "http://localhost:8003";
            FAILOVER_CONTROLLER_URL = "http://localhost:8004";
            SDN_CONTROLLER_URL = "http://localhost:8005";
            OBJECT_STORAGE_URL = "http://localhost:8006";
            REGISTRY_SERVICE_URL = "http://localhost:8001";
            GARAGE_INTERNAL_HOST = "127.0.0.1";
            RELEASE_BASE_URL = cfg.updater.releaseBaseUrl;
            CSFX_SSH_APPROVAL_REQUIRED = lib.boolToString cfg.ssh.approvalRequired;
            CSFX_SSH_HARDWARE_KEY_REQUIRED = lib.boolToString cfg.ssh.hardwareKeyRequired;
          } // lib.optionalAttrs hasSiteBuilder {
            SITE_BUILDER_URL = "http://localhost:${toString siteBuilderPort}";
          } // lib.optionalAttrs hasDashboard { APP_URL = dashboardUrl; };
        };

        csfx-dashboard = lib.mkIf hasDashboard {
          description = "CSFX Dashboard";
          after = [ "network.target" "csfx-api-gateway.service" ];
          wants = [ "csfx-api-gateway.service" ];
          wantedBy = [ "multi-user.target" ];
          unitConfig = controlPlaneOnly;
          environment = {
            HOST = "127.0.0.1";
            PORT = toString dashboardPort;
            API_GATEWAY_URL = "https://localhost:8000";
            PROTOCOL_HEADER = "x-forwarded-proto";
            HOST_HEADER = "x-forwarded-host";
          };
          serviceConfig = {
            ExecStart = dashboardLauncher;
            LoadCredential = [ clusterCaCredential ];
            Restart = "on-failure";
            RestartSec = "5s";
            DynamicUser = true;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
          };
        };

        csfx-registry = mkService {
          name = "csfx-registry";
          description = "CSFX Registry";
          bin = registryBin;
          binName = "registry";
          secrets = [ "DATABASE_URL" "CSFX_INTERNAL_TOKEN" ];
          extraEnv = {
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            API_GATEWAY_URL = "https://localhost:8000";
          };
        };

        csfx-scheduler = mkService {
          name = "csfx-scheduler";
          description = "CSFX Scheduler";
          bin = schedulerBin;
          binName = "scheduler";
          secrets = [ "DATABASE_URL" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" "CSFX_INTERNAL_TOKEN" ];
          extraEnv = {
            SCHEDULER_STRATEGY = cfg.schedulerStrategy;
          };
        };

        csfx-volume-manager = mkService {
          name = "csfx-volume-manager";
          description = "CSFX Volume Manager";
          bin = volumeManagerBin;
          binName = "volume-manager";
          secrets = [ "DATABASE_URL" "CSFX_INTERNAL_TOKEN" ];
          path = lib.optionals cephEnabled [ pkgs.ceph-client ];
          extraEnv = cephEnv;
          extraServiceConfig = cephServiceConfig;
        };

        csfx-failover-controller = mkService {
          name = "csfx-failover-controller";
          description = "CSFX Failover Controller";
          bin = failoverBin;
          binName = "failover-controller";
          secrets = [ "DATABASE_URL" "CSFX_INTERNAL_TOKEN" ];
          extraEnv = {
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            VOLUME_MANAGER_URL = "http://localhost:8003";
          };
        };

        csfx-sdn-controller = mkService {
          name = "csfx-sdn-controller";
          description = "CSFX SDN Controller";
          bin = sdnBin;
          binName = "sdn-controller";
          secrets = [ "DATABASE_URL" "CSFX_INTERNAL_TOKEN" ];
        };

        csfx-object-storage = lib.mkIf hasObjectStorage (mkService {
          name = "csfx-object-storage";
          description = "CSFX Object Storage";
          bin = objectStorageBin;
          binName = "object-storage";
          secrets = [ "DATABASE_URL" "GARAGE_ADMIN_TOKEN" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_INTERNAL_TOKEN" ];
          after = [ "garage.service" ];
          requires = [ "garage.service" ];
          extraEnv = {
            OBJECT_STORAGE_PORT = "8006";
            GARAGE_ZONE = config.services.csfx-garage.zone;
            GARAGE_DATA_DIR = config.services.csfx-garage.dataDir;
          };
          extraServiceConfig = {
            SupplementaryGroups = [ "csfx-garage-data" ];
          };
        });

        csfx-site-env = lib.mkIf hasSiteBuilder {
          description = "CSFX site hosting environment";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" "csfx-cluster-env.service" ];
          wants = [ "network-online.target" ];
          unitConfig = controlPlaneOnly;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = "csfx-site";
            RuntimeDirectoryPreserve = "yes";
            EnvironmentFile = "-${clusterEnvPath}";
            ExecStart = siteEnvScript;
          };
        };

        csfx-site-builder = lib.mkIf hasSiteBuilder (mkService {
          name = "csfx-site-builder";
          description = "CSFX Site Builder";
          bin = siteBuilderBin;
          binName = "site-builder";
          secrets = [ "DATABASE_URL" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" "CSFX_SITE_SECRET" "CSFX_INTERNAL_TOKEN" ];
          after = [ "csfx-site-env.service" "csfx-scheduler.service" ];
          requires = [ "csfx-site-env.service" ];
          path = [ pkgs.git ];
          extraEnv = {
            HOME = "/tmp";
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            SITE_BUILDER_PORT = toString siteBuilderPort;
            SITE_EDGE_PORT = toString siteEdgePort;
            CSFX_SITE_BUILDER_IMAGE = "ghcr.io/csfx-cloud/csfx-site-builder:latest";
            CSFX_SITE_REGISTRY_INSECURE = "1";
          };
          envFiles = [ siteEnvFile ];
        });

        csfx-updater = lib.mkIf hasUpdater {
          description = "CSFX Updater — resolves versions and coordinates node updates via etcd";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" "etcd.service" ];
          wants = [ "network-online.target" ];
          requires = [ "etcd.service" ];
          unitConfig = controlPlaneOnly;
          path = [ config.nix.package pkgs.systemd pkgs.gnutar pkgs.zstd pkgs.coreutils ];
          serviceConfig = {
            ExecStart = "${updaterRun}";
            Restart = "on-failure";
            RestartSec = "10s";
            User = "root";
          };
          environment = {
            ETCD_ENDPOINTS = cfg.etcdEndpoints;
            RELEASE_BASE_URL = cfg.updater.releaseBaseUrl;
            POLL_INTERVAL_SECS = toString cfg.updater.pollIntervalSecs;
            GATEWAY_URL = "https://localhost:8000";
            HEALTH_CHECK_TIMEOUT_SECS = "120";
            HEALTH_CHECK_RETRY_INTERVAL_SECS = "5";
          };
        };
      };

      paths.csfx-join-apply = {
        description = "CSFX web join request";
        wantedBy = [ "multi-user.target" ];
        pathConfig.PathExists = joinRequestFile;
      };

      tmpfiles.rules = [
        "d /run/postgresql 0755 patroni patroni -"
      ];
    };

    environment.systemPackages = [ statusScript ];
  };
}
