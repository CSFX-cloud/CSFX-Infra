{ config, lib, pkgs, versions, ... }:

let
  cfg = config.services.csfx-agent;
  arch = if pkgs.stdenv.isAarch64 then "arm64" else "amd64";
  qemuSystemBinary =
    if pkgs.stdenv.isAarch64 then "qemu-system-aarch64" else "qemu-system-x86_64";
  csfxOvmf = pkgs.callPackage ../../pkgs/csfx-ovmf.nix { };
  agentSrc = pkgs.fetchurl {
    inherit (versions.csfx.agent.${arch}) url sha256;
  };

  requireTouchForSudo = _: prev: {
    pam_rssh = prev.pam_rssh.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ../../pkgs/pam-rssh-touch-required.patch ];
    });
  };

  agentBin = pkgs.runCommand "csfx-agent" { } ''
    mkdir -p $out/bin
    cp ${agentSrc} $out/bin/csfx-agent
    chmod +x $out/bin/csfx-agent
  '';

  firecrackerRelease =
    let
      cpu = if pkgs.stdenv.isAarch64 then "aarch64" else "x86_64";
      release = "release-v1.13.2-${cpu}";
    in
    pkgs.runCommand "firecracker-release" { } ''
      mkdir -p $out/bin
      tar -xzf ${pkgs.fetchurl versions.firecracker.${arch}} -C $TMPDIR
      install -m755 $TMPDIR/${release}/firecracker-v1.13.2-${cpu} $out/bin/firecracker
      install -m755 $TMPDIR/${release}/jailer-v1.13.2-${cpu} $out/bin/jailer
    '';

  guestInitSrc = pkgs.fetchurl {
    inherit (versions.csfx.guestInit.${arch}) url sha256;
  };

  guestInitBin = pkgs.runCommand "csfx-guest-init" { } ''
    mkdir -p $out/bin
    cp ${guestInitSrc} $out/bin/csfx-guest-init
    chmod +x $out/bin/csfx-guest-init
  '';

  localVolumeDir = "/var/lib/csfx-agent/volumes";
  sshTrustDir = "/var/lib/csfx-ssh";
  sshTrustMaxAgeMinutes = 7 * 24 * 60;

  volumeEnvironment = {
    CSFX_LOCAL_VOLUME_DIR = localVolumeDir;
    CEPH_NODE_KEYRING = "/var/lib/csfx-agent/ceph.keyring";
  } // lib.optionalAttrs (cfg.cephMonHosts != "") {
    CEPH_MON_HOSTS = cfg.cephMonHosts;
  };

  rbdUnit = action: {
    description = "CSFX rbd ${action} of %I";
    path = [ pkgs.util-linux pkgs.ceph-client ];
    environment = volumeEnvironment;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${cfg.package}/bin/csfx-agent --rbd ${action} %I";
      TimeoutStartSec = 120;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
    };
  };

  vmmKinds = lib.optional cfg.enableFirecracker "firecracker" ++ lib.optional cfg.enableQemu "qemu";

  vmmUnit = kind: extra: lib.recursiveUpdate
    {
      description = "CSFX ${kind} virtual machine %i";
      serviceConfig = {
        ExecStartPre = "${lib.optionalString (kind == "qemu") "+"}${cfg.package}/bin/csfx-agent --vmm-prepare ${kind} %i";
        ExecStart = "${cfg.package}/bin/csfx-agent --vmm-exec ${kind} %i";
        Slice = "system.slice";
        UMask = "0007";
      };
      unitConfig.CollectMode = "inactive-or-failed";
    }
    extra;

  defaultGuestKernel = pkgs.callPackage ../../pkgs/csfx-guest-kernel.nix { inherit versions; };
in
{
  imports = [ ../storage/csfx-ceph.nix ];

  options.services.csfx-agent = {
    enable = lib.mkEnableOption "CSFX agent daemon";

    package = lib.mkOption {
      type = lib.types.package;
      default = agentBin;
      readOnly = true;
      internal = true;
      description = "Agent package, shared with the master join service";
    };

    gatewayUrl = lib.mkOption {
      type = lib.types.str;
      description = "URL of the CSFX API gateway";
    };

    heartbeatInterval = lib.mkOption {
      type = lib.types.int;
      default = 30;
      description = "Heartbeat interval in seconds";
    };

    registrationToken = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Registration token (required unless CSFX_JOIN is provided)";
    };

    wgEndpoint = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "WireGuard endpoint (host:port) this agent is reachable at for VPN/tunnel peering. Required for VPN and node-reboot features.";
    };

    agentPort = lib.mkOption {
      type = lib.types.port;
      default = 7443;
      description = "Port the agent's inbound HTTP server (logs, exec, power, metrics stream) listens on. Must match the port the control plane uses to reach this agent over the management tunnel.";
    };

    advertiseInterface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eth0";
      description = ''
        Network interface whose IPv4 address the agent advertises to the control plane, for the management tunnel and for the DNS records of gateways.
        Null uses the address of the default route. Set it on hosts with several networks. Ignored when wgEndpoint is set.
      '';
    };

    enableSsh = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Run sshd for the csfx user, trusting only short-lived certificates from the cluster OpenBao SSH CA that name this node. sudo needs a forwarded hardware key registered with csfx-ssh-sudo-key";
    };

    sshHardwareKeyRequired = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Let sshd accept only certificates of FIDO hardware keys (sk-ssh-ed25519, sk-ecdsa-sha2-nistp256) on this node";
    };

    tpmTcti = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "swtpm:host=127.0.0.1,port=2321";
      description = "TCTI that reaches the TPM holding the agent key, for a software TPM. The default uses /dev/tpmrm0 when the node has one";
    };

    enableFirecracker = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Firecracker microVM workload support (requires KVM)";
    };

    enableQemu = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable QEMU/KVM full-virtualization VM workload support (requires KVM)";
    };

    guestKernelPath = lib.mkOption {
      type = lib.types.path;
      default = defaultGuestKernel;
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/csfx-guest-kernel.nix { }";
      description = "Path to the uncompressed guest kernel image (vmlinux) used to boot microVMs. Defaults to the CSFX guest kernel built from the sources pinned in versions.nix.";
    };

    cephMonHosts = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Comma-separated Ceph monitor hosts (e.g. ceph-mon1:6789,ceph-mon2:6789). Volumes created without Ceph are backed by loop devices on local image files.";
    };

    cephClientName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      visible = false;
    };

    cephKeyringPath = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      visible = false;
    };

    localDns = {
      zone = lib.mkOption {
        type = lib.types.str;
        default = "csfx.internal";
        description = "Platform DNS zone, must match services.csfx-ingress.localZone on the masters.";
      };

      servers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "192.168.1.10" "192.168.1.11" ];
        description = "Master addresses that serve the platform zone, workloads resolve the zone through their resource group resolver which forwards here. Empty disables the forwarding.";
      };
    };

    registryMirror = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Host:port of the CSFX OCI registry pull-through cache. When set, workload image pulls are routed through this mirror instead of hitting upstream registries directly.";
    };
  };

  config = lib.mkIf cfg.enable {
    warnings = lib.optional (cfg.cephClientName != null || cfg.cephKeyringPath != null)
      "services.csfx-agent.cephClientName and cephKeyringPath are ignored, every node receives its own Ceph key. Remove the old keyring file from the node"
    ++ lib.optional (cfg.enableSsh && cfg.registrationToken != "")
      "services.csfx-agent.registrationToken carries no cluster CA fingerprint. Join with CSFX_JOIN in /etc/csfx/agent-join.env or place the cluster CA at /etc/csfx/ca.crt, otherwise ssh stays closed on this node";

    environment.systemPackages = [ pkgs.wireguard-tools pkgs.iproute2 ];

    networking.firewall = {
      allowedUDPPorts = [ 51820 ];
      interfaces."wgmgmt0".allowedTCPPorts = [ cfg.agentPort ];
      interfaces."csfxrg+" = {
        allowedTCPPorts = [ 53 cfg.agentPort ];
        allowedUDPPorts = [ 53 67 ];
      };
    };

    boot.kernelModules = [
      "wireguard"
      "bridge"
      "rbd"
      "cbc"
      "nf_tables"
      "nft_ct"
      "nft_nat"
      "nft_chain_nat"
      "nft_masq"
      "nft_meta_bridge"
      "nft_reject_inet"
      "nft_reject_ipv4"
      "nft_reject_bridge"
      "nft_numgen"
      "nft_fib_inet"
    ]
    ++ lib.optionals (cfg.enableFirecracker || cfg.enableQemu) [ "kvm" "kvm-intel" "kvm-amd" "tun" "vhost_net" ];

    services.udev.extraRules = lib.mkIf (cfg.enableFirecracker || cfg.enableQemu) ''
      KERNEL=="kvm", GROUP="kvm", MODE="0660"
      SUBSYSTEM=="block", KERNEL=="rbd[0-9]*", OWNER="csfx-agent", GROUP="disk", MODE="0660"
      SUBSYSTEM=="block", KERNEL=="loop[0-9]*", ATTR{loop/backing_file}=="${localVolumeDir}/*", OWNER="csfx-agent", GROUP="disk", MODE="0660"
    '';

    security = {
      polkit.enable = true;
      polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          var managedUnits = ["reboot.target", "poweroff.target"];
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              managedUnits.indexOf(action.lookup("unit")) !== -1 &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          var powerActions = [
            "org.freedesktop.login1.reboot",
            "org.freedesktop.login1.reboot-multiple-sessions",
            "org.freedesktop.login1.reboot-ignore-inhibit",
            "org.freedesktop.login1.power-off",
            "org.freedesktop.login1.power-off-multiple-sessions",
            "org.freedesktop.login1.power-off-ignore-inhibit"
          ];
          if (powerActions.indexOf(action.id) !== -1 &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          var vmmUnit = /^csfx-vmm-(${lib.concatStringsSep "|" vmmKinds})@[A-Za-z0-9-]+\.service$/;
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              vmmUnit.test(action.lookup("unit") || "") &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          ${lib.optionalString cfg.enableSsh ''
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              (action.lookup("unit") == "sshd.service" && ["start", "stop"].indexOf(action.lookup("verb")) !== -1 ||
               action.lookup("unit") == "csfx-ssh-trust.service" && action.lookup("verb") == "start") &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          ''}
          var growUnit = /^csfx-fsgrow@(rbd|loop)[0-9]+\.service$/;
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("verb") == "start" &&
              growUnit.test(action.lookup("unit") || "") &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("verb") == "start" &&
              action.lookup("unit") == "csfx-ceph-apply.service" &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          var rbdUnit = /^csfx-rbd-(map|unmap)@[A-Za-z0-9:_.\\-]+\.service$/;
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("verb") == "start" &&
              rbdUnit.test(action.lookup("unit") || "") &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
          var legacyVmUnit = /^csfx-(jailer|qemu)-[A-Za-z0-9]+\.service$/;
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("verb") == "stop" &&
              legacyVmUnit.test(action.lookup("unit") || "") &&
              subject.user == "csfx-agent") {
            return polkit.Result.YES;
          }
        });
      '';
      pam = lib.mkIf cfg.enableSsh {
        rssh = {
          enable = true;
          settings = {
            auth_key_file = "${sshTrustDir}/sudo-keys";
            cue = true;
          };
        };
        services.sudo.rssh = true;
      };
    };

    users = {
      users = {
        csfx-agent = {
          isSystemUser = true;
          group = "csfx-agent";
          home = "/var/lib/csfx-agent";
          createHome = true;
          extraGroups = [ "systemd-journal" "tss" ] ++ lib.optionals (cfg.enableFirecracker || cfg.enableQemu) [ "kvm" ];
        };
        csfx-updater = {
          isSystemUser = true;
          group = "csfx-updater";
          home = "/var/lib/csfx-updater";
          createHome = true;
        };
      };
      groups = {
        csfx-agent = { };
        csfx-updater = { };
      };
    };

    systemd = {
      tmpfiles.rules = [
        "d /var/lib/csfx-agent 0750 csfx-agent csfx-agent -"
        "d /var/lib/csfx-updater 0751 csfx-updater csfx-updater -"
        "d /var/lib/csfx/update 0770 csfx-agent csfx-updater -"
        "d /var/lib/csfx 0750 csfx-agent csfx-updater -"
      ] ++ lib.optionals (cfg.cephMonHosts != "") [
        "d /mnt/csfx-volumes 0750 csfx-agent csfx-agent -"
      ] ++ lib.optionals cfg.enableSsh [
        "d ${sshTrustDir} 0755 root root -"
        "d ${sshTrustDir}/principals 0755 root root -"
      ];
      services = {
        csfx-agent = {
          description = "CSFX Agent";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" "csfx-cp-ready.service" ];
          wants = [ "network-online.target" "csfx-cp-ready.service" ];

          path = [ pkgs.nftables pkgs.wireguard-tools pkgs.iproute2 pkgs.util-linux pkgs.coredns pkgs.acl pkgs.tpm2-tools ]
            ++ lib.optionals cfg.enableFirecracker [ firecrackerRelease pkgs.e2fsprogs ]
            ++ lib.optionals cfg.enableQemu [ pkgs.qemu_kvm pkgs.dnsmasq ]
            ++ [ pkgs.ceph-client ];

          serviceConfig = {
            ExecStart = "${agentBin}/bin/csfx-agent";
            EnvironmentFile = [ "-/run/csfx/local-agent-join.env" "-/etc/csfx/agent-join.env" ];
            User = "csfx-agent";
            Group = "csfx-agent";
            Restart = "on-failure";
            RestartSec = "10s";
            PrivateTmp = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ "/var/lib/csfx-agent" "/var/lib/csfx" ]
              ++ lib.optionals (cfg.cephMonHosts != "") [ "/mnt/csfx-volumes" ];
            NoNewPrivileges = true;
            CapabilityBoundingSet = [ "CAP_NET_ADMIN" "CAP_NET_RAW" "CAP_NET_BIND_SERVICE" "CAP_CHOWN" "CAP_FOWNER" ];
            AmbientCapabilities = [ "CAP_NET_ADMIN" "CAP_NET_RAW" "CAP_NET_BIND_SERVICE" "CAP_CHOWN" "CAP_FOWNER" ];
            MemoryMax = "2G";
          };

          environment = {
            CSFX_GATEWAY_URL = cfg.gatewayUrl;
            CSFX_HEARTBEAT_INTERVAL = toString cfg.heartbeatInterval;
            CSFX_AGENT_PORT = toString cfg.agentPort;
            CSFX_LOCAL_ZONE = cfg.localDns.zone;
          } // lib.optionalAttrs cfg.enableSsh {
            CSFX_SSH_CONTROL = "1";
          } // lib.optionalAttrs (cfg.tpmTcti != null) {
            TPM2TOOLS_TCTI = cfg.tpmTcti;
          } // lib.optionalAttrs (cfg.registrationToken != "") {
            CSFX_REGISTRATION_TOKEN = cfg.registrationToken;
          } // lib.optionalAttrs (cfg.wgEndpoint != null) {
            CSFX_WG_ENDPOINT = cfg.wgEndpoint;
          } // lib.optionalAttrs (cfg.advertiseInterface != null) {
            CSFX_ADVERTISE_INTERFACE = cfg.advertiseInterface;
          } // volumeEnvironment // lib.optionalAttrs cfg.enableFirecracker {
            CSFX_FIRECRACKER_BIN_PATH = "${firecrackerRelease}/bin/firecracker";
          } // lib.optionalAttrs cfg.enableQemu {
            CSFX_QEMU_BIN_PATH = "${pkgs.qemu_kvm}/bin/${qemuSystemBinary}";
          } // lib.optionalAttrs (cfg.enableQemu && pkgs.stdenv.isAarch64) {
            CSFX_QEMU_FIRMWARE_CODE_PATH = "${csfxOvmf.fd}/FV/AAVMF_CODE.fd";
            CSFX_QEMU_FIRMWARE_VARS_PATH = "${csfxOvmf.fd}/FV/AAVMF_VARS.fd";
          } // lib.optionalAttrs (cfg.registryMirror != null) {
            CSFX_REGISTRY_MIRROR = cfg.registryMirror;
          } // lib.optionalAttrs (cfg.localDns.servers != [ ]) {
            CSFX_LOCAL_DNS_SERVERS = lib.concatStringsSep "," cfg.localDns.servers;
          };
        };

        "csfx-vmm-firecracker@" = lib.mkIf cfg.enableFirecracker (vmmUnit "firecracker" {
          path = [ firecrackerRelease pkgs.acl ];
          environment.CSFX_FIRECRACKER_BIN_PATH = "${firecrackerRelease}/bin/firecracker";
          serviceConfig = {
            ExecStartPost = "${cfg.package}/bin/csfx-agent --vmm-started firecracker %i";
            ExecStopPost = "${cfg.package}/bin/csfx-agent --vmm-cleanup firecracker %i";
          };
        });

        "csfx-rbd-map@" = rbdUnit "map";
        "csfx-rbd-unmap@" = rbdUnit "unmap";

        "csfx-vmm-qemu@" = lib.mkIf cfg.enableQemu (vmmUnit "qemu" {
          path = [ pkgs.util-linux ];
          environment.CSFX_QEMU_BIN_PATH = "${pkgs.qemu_kvm}/bin/${qemuSystemBinary}";
          serviceConfig = {
            CapabilityBoundingSet = [ "CAP_SETUID" "CAP_SETGID" "CAP_SETPCAP" "CAP_DAC_READ_SEARCH" ];
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            DeviceAllow = [ "/dev/kvm rw" "/dev/net/tun rw" "block-rbd rw" "block-loop rw" ];
            TemporaryFileSystem = "/var/lib/csfx-agent:ro";
            BindPaths = [ "/dev/kvm" "/dev/net/tun" "/var/lib/csfx-agent/qemu/%i" ];
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            RestrictSUIDSGID = true;
            RestrictRealtime = true;
            LockPersonality = true;
          };
        });

        "csfx-fsgrow@" = {
          description = "CSFX volume filesystem grow on %i";
          path = [ pkgs.e2fsprogs ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${cfg.package}/bin/csfx-agent --grow-filesystem %i";
            DynamicUser = true;
            SupplementaryGroups = [ "disk" ];
            CapabilityBoundingSet = "";
            NoNewPrivileges = true;
            PrivateNetwork = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            RestrictNamespaces = true;
            RestrictRealtime = true;
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = "@system-service";
            DevicePolicy = "closed";
            DeviceAllow = "/dev/%i rw";
            MemoryMax = "1G";
            TimeoutStartSec = 600;
          };
        };

        csfx-ssh-trust = lib.mkIf cfg.enableSsh {
          description = "CSFX ssh user ca and principals";
          serviceConfig = {
            Type = "oneshot";
            EnvironmentFile = "-/etc/csfx/agent-join.env";
            ExecStart = "${cfg.package}/bin/csfx-agent --ssh-trust";
            ReadWritePaths = [ sshTrustDir ];
            CapabilityBoundingSet = "CAP_DAC_READ_SEARCH";
            NoNewPrivileges = true;
            PrivateNetwork = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            MemoryMax = "64M";
            TimeoutStartSec = 30;
          };
        };

        csfx-ssh-trust-expiry = lib.mkIf cfg.enableSsh {
          description = "Remove ssh trust that the cluster no longer renews";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.findutils}/bin/find ${sshTrustDir} \\( -name user-ca.pub -o -name sudo-keys \\) -mmin +${toString sshTrustMaxAgeMinutes} -print -delete";
            ReadWritePaths = [ sshTrustDir ];
            CapabilityBoundingSet = "";
            NoNewPrivileges = true;
            PrivateNetwork = true;
            ProtectSystem = "strict";
            ProtectHome = true;
          };
        };

        csfx-guest-kernel-link = lib.mkIf cfg.enableFirecracker {
          description = "Link CSFX guest kernel image into agent state directory";
          wantedBy = [ "csfx-agent.service" ];
          before = [ "csfx-agent.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/ln -sf ${cfg.guestKernelPath} /var/lib/csfx-agent/vmlinux";
          };
        };

        csfx-guest-init-link = lib.mkIf cfg.enableFirecracker {
          description = "Link CSFX guest-init binary into agent state directory";
          wantedBy = [ "csfx-agent.service" ];
          before = [ "csfx-agent.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/ln -sf ${guestInitBin}/bin/csfx-guest-init /var/lib/csfx-agent/csfx-guest-init";
          };
        };
      };
    };

    systemd.timers.csfx-ssh-trust-expiry = lib.mkIf cfg.enableSsh {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "15min";
        OnUnitActiveSec = "1h";
      };
    };

    services.openssh = lib.mkIf cfg.enableSsh {
      enable = true;
      authorizedKeysFiles = lib.mkForce [ "none" ];
      settings = {
        PermitRootLogin = "no";
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        AllowUsers = [ "csfx" ];
        TrustedUserCAKeys = "${sshTrustDir}/user-ca.pub";
        AuthorizedPrincipalsFile = "${sshTrustDir}/principals/%u";
        PubkeyAcceptedAlgorithms = lib.mkIf cfg.sshHardwareKeyRequired
          "sk-ssh-ed25519-cert-v01@openssh.com,sk-ecdsa-sha2-nistp256-cert-v01@openssh.com";
      };
    };

    nixpkgs.overlays = lib.mkIf cfg.enableSsh [ requireTouchForSudo ];

    security.tpm2.enable = true;

    systemd.services.sshd.wantedBy = lib.mkIf cfg.enableSsh (lib.mkForce [ ]);

    systemd.services."serial-getty@ttyS0".enable = false;

    users.users.csfx = lib.mkIf cfg.enableSsh {
      isNormalUser = true;
      group = "csfx";
      extraGroups = [ "wheel" ];
      hashedPassword = "!";
    };

    users.groups.csfx = lib.mkIf cfg.enableSsh { };
  };
}
