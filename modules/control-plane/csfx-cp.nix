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

  databaseRoles = import ./database-roles.nix { inherit pkgs; };
  etcd = import ./etcd-access.nix { inherit pkgs; };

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
  gatewayPort = 8000;
  siteBuilderPort = 8007;
  hasDashboard = cfg.dashboard.assets != null;
  dashboardPort = 3000;
  dashboardUrl = "http://127.0.0.1:${toString dashboardPort}";
  dashboardLauncher = pkgs.writeShellScript "csfx-dashboard" ''
    export NODE_EXTRA_CA_CERTS="$CREDENTIALS_DIRECTORY/ca.crt"
    exec ${pkgs.nodejs}/bin/node ${cfg.dashboard.assets}
  '';
  siteEdgePort = 8010;
  functionInvokerPort = 8011;
  siteRegistryPort = 5060;
  siteRegistry = lib.attrByPath [ "services" "csfx-site-registry" ] { enable = false; } config;
  mirrorPort = 5050;

  advertiseInterface = lib.attrByPath [ "services" "csfx-agent" "advertiseInterface" ] null config;

  siteEnvScript = import ./site-env-script.nix {
    inherit pkgs lib advertiseInterface;
    siteBuilderImage = versions.siteBuilderImage or "";
    file = siteEnvFile;
    ports = {
      gateway = gatewayPort;
      registry = siteRegistryPort;
      mirror = mirrorPort;
      edge = siteEdgePort;
      invoker = functionInvokerPort;
    };
  };

  clusterCaCredential = "ca.crt:/etc/csfx/ca.crt";

  commonEnv = {
    DATABASE_URL = cfg.dbUrl;
    ETCD_ENDPOINTS = cfg.etcdEndpoints;
  };

  scopedEnv = import ./scoped-env.nix {
    inherit pkgs lib databaseRoles;
    inherit (cfg) envFile;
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
    let
      scoped = scopedEnv name secrets;
      etcdUser = etcd.serviceUsers.${name} or null;
      usesEtcd = etcdUser != null;
      openbaoCredentials = config.services.csfx-openbao.serviceCredentials.${name} or [ ];
      usesOpenbao = openbaoCredentials != [ ];
    in
    {
      inherit description path;
      after = [ "network.target" "etcd.service" "csfx-migrate.service" ]
        ++ lib.optionals usesOpenbao [ "csfx-openbao.service" "csfx-openbao-init.service" ] ++ after;
      requires = [ "csfx-migrate.service" ] ++ requires;
      wants = lib.optional usesOpenbao "csfx-openbao.service" ++ wants;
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
        LoadCredential = lib.optional clusterCa clusterCaCredential
          ++ lib.optionals usesEtcd (etcd.credentials etcdUser)
          ++ openbaoCredentials
          ++ lib.toList (extraServiceConfig.LoadCredential or [ ]);
      };
      environment = commonEnv // lib.optionalAttrs usesEtcd (etcd.environment name) // lib.optionalAttrs clusterCa { CSFX_CA_CERT_PATH = "%d/ca.crt"; } // extraEnv // { LISTEN_ADDR = listenAddr; };
    };

in
{
  imports = [ ./etcd-auth.nix ./ceph-keys.nix ];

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
      default = etcd.endpoint;
    };

    envFile = lib.mkOption {
      type = lib.types.path;
      default = "/etc/csfx/cp.env";
      description = "Path to environment file with secrets";
    };

    kubernetes.nodeImages = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = lib.literalExpression ''{ "v1.37" = "ghcr.io/csfx-cloud/csfx-rke2-node:1.0.0"; }'';
      description = "RKE2 node images offered for Kubernetes clusters, keyed by version. Cluster creation is refused while empty.";
    };

    postgres.nodeImages = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = versions.postgresNodeImages or { };
      example = lib.literalExpression ''{ "17" = "ghcr.io/csfx-cloud/csfx-postgres-node:1.0.0-pg17"; }'';
      description = "PostgreSQL node images offered for managed databases, keyed by major version. Defaults to the images pinned in versions.nix by the release. Database creation is refused while empty.";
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
        description = "Comma separated monitors of an external Ceph cluster. Empty lets the nodes run a managed Ceph cluster once three of them have storage for it";
      };

      clientName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        visible = false;
      };

      keyringPath = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Keyring allowed to manage Ceph users, such as the admin keyring. Only root reads it, to create the volume manager client and the node keys. Defaults to /etc/ceph/ceph.client.admin.keyring";
      };
    };

    ssh = {
      approvalRequired = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Refuse approvals of an admin SSH certificate by the admin who requested it. Every certificate needs the signature of a hardware key registered with csfx-ssh-approver, whatever this is set to";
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

    auditSyslogAddress = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "syslog.example.com:601";
      description = "Syslog server that receives a copy of all audit records over plain TCP, empty turns the copy off. Point it at a local relay when the path needs encryption";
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

    networking.firewall.allowedTCPPorts = lib.mkIf hasSiteBuilder [ siteRegistryPort siteEdgePort functionInvokerPort ];

    services = {
      patroni = {
        enable = true;
        scope = "csfx";
        name = config.networking.hostName;
        nodeIp = "127.0.0.1";
        postgresqlPackage = pkgs.postgresql_16;

        settings = {
          etcd3 = {
            hosts = [ "127.0.0.1:2379" ];
            protocol = "https";
            cacert = etcd.credentialPath "patroni" "etcd-ca.crt";
            cert = etcd.credentialPath "patroni" "etcd.crt";
            key = etcd.credentialPath "patroni" "etcd.key";
            username = "patroni";
            use_proxies = true;
          };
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
          };
          postgresql.pg_hba = lib.mkDefault [
            "local all all md5"
            "host replication replicator 127.0.0.1/32 md5"
            "host all all 127.0.0.1/32 md5"
          ];
          postgresql.authentication = {
            replication.username = "replicator";
            superuser.username = "postgres";
          };
        };

        environmentFiles = {
          PATRONI_SUPERUSER_PASSWORD = "/etc/csfx/patroni-superuser-password";
          PATRONI_REPLICATION_PASSWORD = "/etc/csfx/patroni-replication-password";
          PATRONI_ETCD3_PASSWORD = "${etcd.directory}/patroni-password";
        };
      };

      etcd = {
        enable = true;
        listenClientUrls = [ etcd.endpoint ];
        advertiseClientUrls = [ etcd.endpoint ];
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
            ExecStart = databaseRoles.initScript cfg.envFile;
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
          secrets = [ "DATABASE_URL" "JWT_SECRET" "JWT_SECRET_ACCEPTED" "CSFX_SECRET_KEY" "GARAGE_ADMIN_TOKEN" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" "CSFX_SITE_SECRET" ];
          listenAddr = "0.0.0.0";
          stateDirectory = "csfx-cp";
          path = [ pkgs.postgresql_16 ];
          after = [ "csfx-registry.service" "csfx-setup-code.service" "csfx-site-env.service" ];
          requires = [ "csfx-registry.service" "csfx-setup-code.service" ];
          wants = lib.optional hasSiteBuilder "csfx-site-env.service";
          envFiles = lib.optional hasSiteBuilder "-${siteEnvFile}";
          extraServiceConfig.LoadCredential = [ "setup-code:${setupCodeFile}" ];
          extraServiceConfig.SupplementaryGroups = [ "csfx-etcd-members" ];
          extraEnv = {
            CSFX_ETCD_MEMBER_SOCKET = "/run/csfx-etcd-members.sock";
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            VOLUME_MANAGER_URL = "http://localhost:8003";
            FAILOVER_CONTROLLER_URL = "http://localhost:8004";
            SDN_CONTROLLER_URL = "http://localhost:8005";
            CSFX_AUDIT_SYSLOG_ADDR = cfg.auditSyslogAddress;
            OBJECT_STORAGE_URL = "http://localhost:8006";
            REGISTRY_SERVICE_URL = "http://localhost:8001";
            GARAGE_INTERNAL_HOST = "127.0.0.1";
            RELEASE_BASE_URL = cfg.updater.releaseBaseUrl;
            CSFX_SSH_APPROVAL_REQUIRED = lib.boolToString cfg.ssh.approvalRequired;
            CSFX_SSH_HARDWARE_KEY_REQUIRED = lib.boolToString cfg.ssh.hardwareKeyRequired;
            CSFX_RKE2_IMAGES = lib.concatStringsSep "," (lib.mapAttrsToList (version: image: "${version}=${image}") cfg.kubernetes.nodeImages);
            CSFX_POSTGRES_IMAGES = lib.concatStringsSep "," (lib.mapAttrsToList (version: image: "${version}=${image}") cfg.postgres.nodeImages);
          } // lib.optionalAttrs hasSiteBuilder {
            SITE_BUILDER_URL = "http://localhost:${toString siteBuilderPort}";
          } // lib.optionalAttrs siteRegistry.enable {
            CSFX_SITE_REGISTRY_UPSTREAM = "127.0.0.1:${toString siteRegistry.port}";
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
          secrets = [ "DATABASE_URL" ];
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
          secrets = [ "DATABASE_URL" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" ];
          extraEnv = {
            SCHEDULER_STRATEGY = cfg.schedulerStrategy;
          };
        };

        csfx-volume-manager = mkService {
          name = "csfx-volume-manager";
          description = "CSFX Volume Manager";
          bin = volumeManagerBin;
          binName = "volume-manager";
          secrets = [ "DATABASE_URL" ];
        };

        csfx-failover-controller = mkService {
          name = "csfx-failover-controller";
          description = "CSFX Failover Controller";
          bin = failoverBin;
          binName = "failover-controller";
          secrets = [ "DATABASE_URL" ];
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
          secrets = [ "DATABASE_URL" ];
        };

        csfx-object-storage = lib.mkIf hasObjectStorage (mkService {
          name = "csfx-object-storage";
          description = "CSFX Object Storage";
          bin = objectStorageBin;
          binName = "object-storage";
          secrets = [ "DATABASE_URL" "GARAGE_ADMIN_TOKEN" "OBJECT_STORAGE_ENCRYPTION_KEY" ];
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
          secrets = [ "DATABASE_URL" "OBJECT_STORAGE_ENCRYPTION_KEY" "CSFX_ENV_ENCRYPTION_KEY" "CSFX_SITE_SECRET" ];
          after = [ "csfx-site-env.service" "csfx-scheduler.service" ];
          requires = [ "csfx-site-env.service" ];
          path = [ pkgs.git ];
          extraEnv = {
            HOME = "/tmp";
            SCHEDULER_SERVICE_URL = "http://localhost:8002";
            SITE_BUILDER_PORT = toString siteBuilderPort;
            SITE_EDGE_PORT = toString siteEdgePort;
          };
          envFiles = [ siteEnvFile ];
          extraServiceConfig.MemoryMax = "2G";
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
            LoadCredential = etcd.credentials "updater";
            SupplementaryGroups = [ "csfx-etcd-members" ];
          };
          environment = etcd.environment "csfx-updater" // {
            CSFX_ETCD_MEMBER_SOCKET = "/run/csfx-etcd-members.sock";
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

    environment.systemPackages = [ (import ./status-command.nix { inherit pkgs; }) ];
  };
}
