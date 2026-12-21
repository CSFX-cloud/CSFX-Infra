{ config, lib, pkgs, ... }:

let
  agent = config.services.csfx-agent;
  inherit (pkgs) ceph;
  cephRoot = "/var/lib/ceph";

  daemonUnit = kind: extra: lib.recursiveUpdate
    {
      description = "CSFX ceph ${kind} %i";
      after = [ "network-online.target" "csfx-mgmt-up.service" ];
      wants = [ "network-online.target" ];
      path = [ ceph pkgs.util-linux ];
      serviceConfig = {
        ExecStart = "${ceph}/bin/ceph-${kind} -f --cluster ceph --id %i --setuser ceph --setgroup ceph";
        Restart = "on-failure";
        RestartSec = "10s";
        LimitNOFILE = 1048576;
        PrivateTmp = true;
        ProtectHome = true;
      };
    }
    extra;
in
{
  config = lib.mkIf agent.enable {
    users.users.ceph = {
      isSystemUser = true;
      uid = config.ids.uids.ceph;
      group = "ceph";
      extraGroups = [ "disk" ];
      home = cephRoot;
    };
    users.groups.ceph.gid = config.ids.gids.ceph;

    environment.systemPackages = [ ceph ];

    systemd.tmpfiles.rules = [
      "d /etc/ceph 0755 root root -"
      "d /run/ceph 0770 ceph ceph -"
      "d ${cephRoot} 0750 ceph ceph -"
      "d ${cephRoot}/mon 0750 ceph ceph -"
      "d ${cephRoot}/mgr 0750 ceph ceph -"
      "d ${cephRoot}/osd 0750 ceph ceph -"
    ];

    systemd.services = {
      "csfx-ceph-mon@" = daemonUnit "mon" {
        unitConfig.ConditionPathExists = "${cephRoot}/mon/ceph-%i/done";
      };
      "csfx-ceph-mgr@" = daemonUnit "mgr" {
        unitConfig.ConditionPathExists = "${cephRoot}/mgr/ceph-%i/keyring";
      };
      "csfx-ceph-osd@" = daemonUnit "osd" {
        unitConfig.ConditionPathExists = "${cephRoot}/osd/ceph-%i/done";
        serviceConfig = {
          ExecStartPre = "+${agent.package}/bin/csfx-agent --ceph osd-attach %i";
          ExecStart = lib.mkForce "${ceph}/bin/ceph-osd -f --cluster ceph --id %i --setuser ceph --setgroup disk";
        };
      };
      csfx-ceph-apply = {
        description = "CSFX ceph node plan";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" "csfx-mgmt-up.service" ];
        wants = [ "network-online.target" ];
        path = [ ceph pkgs.util-linux pkgs.coreutils ];
        unitConfig.ConditionPathExists = "/var/lib/csfx-agent/ceph/plan.json";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${agent.package}/bin/csfx-agent --ceph apply";
          TimeoutStartSec = 900;
          PrivateTmp = true;
          ProtectHome = true;
        };
      };
    };

    networking.firewall.interfaces."wgmgmt0" = {
      allowedTCPPorts = [ 3300 6789 ];
      allowedTCPPortRanges = [{ from = 6800; to = 7300; }];
    };
  };
}
