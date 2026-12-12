{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-cp;
  enabled = cfg.enable && cfg.ceph.monHosts != "";
  managerClient = "csfx-volume-manager";
  directory = "/etc/csfx/ceph";
  managerKeyring = "${directory}/volume-manager.keyring";
  socket = "/run/csfx-ceph-keys.sock";
  group = "csfx-ceph-keys";
  issuerKeyring =
    if cfg.ceph.keyringPath != null then toString cfg.ceph.keyringPath
    else "/etc/ceph/ceph.client.admin.keyring";

  issuer = ''
    set -euo pipefail

    issuer() {
      local name
      name=$(${pkgs.gnused}/bin/sed -n 's/^\[\(client\.[^]]*\)\]$/\1/p' ${issuerKeyring} | ${pkgs.coreutils}/bin/head -n1)
      ${pkgs.ceph-client}/bin/ceph -m ${lib.escapeShellArg cfg.ceph.monHosts} \
        --keyring ${issuerKeyring} --name "$name" --connect-timeout 30 "$@"
    }
  '';

  clientScript = pkgs.writeShellScript "csfx-ceph-client" ''
    ${issuer}
    umask 077
    ${pkgs.coreutils}/bin/mkdir -p ${directory}
    client=client.${managerClient}
    issuer auth get-or-create "$client" > /dev/null
    issuer auth caps "$client" mgr 'profile rbd' osd 'profile rbd' \
      mon 'profile rbd, allow command "status", allow command "osd pool create", allow command "osd pool set", allow command "osd pool application enable"' > /dev/null
    issuer auth get "$client" -o ${managerKeyring}
  '';

  keyScript = pkgs.writeShellScript "csfx-ceph-key" ''
    ${issuer}
    read -r verb agent pools || true

    refuse() {
      echo "error $1"
      exit 0
    }

    [[ "$agent" =~ ^[0-9a-f]{32}$ ]] || refuse "invalid node id"
    client=client.csfx-node-$agent

    case "$verb" in
      issue)
        caps=""
        IFS=, read -r -a requested <<< "$pools"
        for spec in "''${requested[@]}"; do
          [[ "$spec" =~ ^([A-Za-z0-9._-]{1,64})(/csfx)?$ ]] || refuse "invalid pool name"
          cap="profile rbd pool=''${BASH_REMATCH[1]}"
          [ -z "''${BASH_REMATCH[2]}" ] || cap+=" namespace=csfx"
          caps+="''${caps:+, }$cap"
        done
        [ -n "$caps" ] || refuse "no pool requested"
        issuer auth get-or-create "$client" > /dev/null || refuse "key creation failed"
        current=$(issuer auth get "$client" --format json) || refuse "key lookup failed"
        if [[ "$current" != *"\"osd\":\"$caps\""* ]]; then
          issuer auth caps "$client" mon 'profile rbd' osd "$caps" > /dev/null || refuse "key update failed"
        fi
        echo "[INFO] ceph node key issued client=$client" >&2
        printf '%s\n' "$current"
        ;;
      revoke)
        issuer auth rm "$client" > /dev/null || refuse "key removal failed"
        echo "[INFO] ceph node key revoked client=$client" >&2
        ;;
      *) refuse "unknown request" ;;
    esac
  '';
in
{
  config = lib.mkMerge [
    (lib.mkIf enabled {
      users.groups.${group} = { };

      systemd = {
        services = {
          csfx-ceph-client = {
            description = "CSFX Ceph client of the volume manager";
            wantedBy = [ "multi-user.target" ];
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            unitConfig = {
              ConditionPathExists = cfg.controlPlaneConditions;
              StartLimitIntervalSec = 0;
            };
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = clientScript;
              Restart = "on-failure";
              RestartSec = "15s";
            };
          };

          "csfx-ceph-keys@" = {
            description = "CSFX Ceph node key change";
            serviceConfig = {
              ExecStart = keyScript;
              StandardInput = "socket";
              StandardError = "journal";
            };
          };

          csfx-volume-manager = {
            after = [ "csfx-ceph-client.service" ];
            wants = [ "csfx-ceph-client.service" ];
            path = [ pkgs.ceph-client ];
            environment = {
              CEPH_MON_HOSTS = cfg.ceph.monHosts;
              CEPH_CLIENT_NAME = managerClient;
              CEPH_KEYRING = "%d/ceph.keyring";
              CSFX_CEPH_KEY_SOCKET = socket;
            };
            serviceConfig = {
              LoadCredential = [ "ceph.keyring:${managerKeyring}" ];
              SupplementaryGroups = [ group ];
            };
          };
        };

        sockets.csfx-ceph-keys = {
          description = "CSFX Ceph node key requests";
          wantedBy = [ "sockets.target" ];
          unitConfig.ConditionPathExists = cfg.controlPlaneConditions;
          socketConfig = {
            ListenStream = socket;
            SocketMode = "0660";
            SocketGroup = group;
            Accept = true;
          };
        };
      };
    })
    (lib.mkIf (cfg.enable && cfg.ceph.clientName != null) {
      warnings = [
        "services.csfx-cp.ceph.clientName is ignored, the control plane creates client.${managerClient} with the keyring in ceph.keyringPath"
      ];
    })
  ];
}
