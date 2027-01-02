{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-cp;
  external = cfg.ceph.monHosts != "";
  cephEnv = "/etc/csfx/ceph.env";
  managerClient = "csfx-volume-manager";
  directory = "/etc/csfx/ceph";
  managerKeyring = "${directory}/volume-manager.keyring";
  socket = "/run/csfx-ceph-keys.sock";
  group = "csfx-ceph-keys";
  zoneRule = "csfx-zone";
  issuerKeyring =
    if cfg.ceph.keyringPath != null then toString cfg.ceph.keyringPath
    else "/etc/ceph/ceph.client.admin.keyring";

  issuer = ''
    set -euo pipefail

    issuer() {
      local name
      name=$(${pkgs.gnused}/bin/sed -n 's/^\[\(client\.[^]]*\)\]$/\1/p' ${issuerKeyring} | ${pkgs.coreutils}/bin/head -n1)
      ${pkgs.ceph-client}/bin/ceph ${lib.optionalString external "-m ${lib.escapeShellArg cfg.ceph.monHosts}"} \
        --keyring ${issuerKeyring} --name "$name" --connect-timeout 30 "$@"
    }
  '';

  managerCaps = ''
    manager_client() {
      issuer auth get-or-create client.${managerClient} > /dev/null
      issuer auth caps client.${managerClient} mgr 'profile rbd' osd 'profile rbd' \
        mon 'profile rbd, allow command "status", allow command "osd pool create", allow command "osd pool set", allow command "osd pool application enable"' > /dev/null
    }
  '';

  clientScript = pkgs.writeShellScript "csfx-ceph-client" ''
    ${issuer}
    ${managerCaps}
    umask 077
    ${pkgs.coreutils}/bin/mkdir -p ${directory}
    manager_client
    issuer auth get client.${managerClient} -o ${managerKeyring}
  '';

  keyScript = pkgs.writeShellScript "csfx-ceph-key" ''
    ${issuer}
    ${managerCaps}
    read -r verb agent pools || true

    refuse() {
      echo "error $1"
      exit 0
    }

    osd_id() {
      [[ "$1" =~ ^[0-9]{1,6}$ ]] || refuse "invalid osd id"
    }

    host_range() {
      [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || refuse "invalid host address"
    }

    pool_rules() {
      local names pool rule
      names=$(issuer osd pool ls) || return 1
      for pool in $names; do
        rule=$(issuer osd pool get "$pool" crush_rule) || return 1
        printf '%s %s\n' "$pool" "''${rule#crush_rule: }"
      done
    }

    switch_pools() {
      local current pool rule
      current=$(pool_rules) || refuse "pool rules unavailable"
      while read -r pool rule; do
        [ -n "$pool" ] && [ "$rule" != "$1" ] || continue
        issuer osd pool set "$pool" crush_rule "$1" > /dev/null 2>&1 || refuse "pool rule change failed"
        echo "[INFO] ceph pool rule changed pool=$pool rule=$1" >&2
      done <<< "$current"
    }

    case "$verb" in
      fsid)
        fsid=$(${pkgs.gnused}/bin/sed -n 's/^CEPH_FSID=//p' ${cephEnv} 2> /dev/null || true)
        [ -n "$fsid" ] || refuse "no ceph cluster secrets on this node"
        printf '%s\n' "$fsid"
        exit 0
        ;;
      status) issuer status --format json || refuse "status unavailable"; exit 0 ;;
      mon-ls) issuer mon dump --format json || refuse "mon dump failed"; exit 0 ;;
      osd-ls) issuer osd ls --format json || refuse "osd ls failed"; exit 0 ;;
      osd-tree) issuer osd df tree --format json || refuse "osd tree failed"; exit 0 ;;
      host-zone)
        [[ "$agent" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$ ]] || refuse "invalid host name"
        [[ "$pools" =~ ^${zoneRule}-[a-z0-9-]{1,63}$ ]] || refuse "invalid zone name"
        issuer osd crush move "$agent" "zone=$pools" root=default > /dev/null 2>&1 || refuse "host move failed"
        echo "[INFO] ceph host moved host=$agent zone=$pools" >&2
        exit 0
        ;;
      pool-rules)
        current=$(pool_rules) || refuse "pool rules unavailable"
        [ -z "$current" ] || printf '%s\n' "$current" | ${pkgs.coreutils}/bin/cut -d' ' -f2
        exit 0
        ;;
      pool-domain)
        case "$agent" in
          zone)
            issuer osd crush rule create-replicated ${zoneRule} default zone > /dev/null 2>&1 || refuse "zone rule creation failed"
            switch_pools ${zoneRule}
            ;;
          host) switch_pools replicated_rule ;;
          *) refuse "invalid failure domain" ;;
        esac
        exit 0
        ;;
      osd-new)
        [[ "$agent" =~ ^[0-9a-f-]{36}$ ]] || refuse "invalid osd uuid"
        [[ "$pools" =~ ^[A-Za-z0-9+/=]{40}$ ]] || refuse "invalid osd key"
        printf '{"cephx_secret": "%s"}' "$pools" | issuer osd new "$agent" -i - || refuse "osd creation failed"
        exit 0
        ;;
      osd-out) osd_id "$agent"; issuer osd out "$agent" > /dev/null 2>&1 || refuse "osd out failed"; exit 0 ;;
      osd-in) osd_id "$agent"; issuer osd in "$agent" > /dev/null 2>&1 || refuse "osd in failed"; exit 0 ;;
      osd-reweight)
        osd_id "$agent"
        [[ "$pools" =~ ^[0-9]{1,6}\.[0-9]{5}$ ]] || refuse "invalid crush weight"
        issuer osd crush reweight "osd.$agent" "$pools" > /dev/null 2>&1 || refuse "osd reweight failed"
        exit 0
        ;;
      osd-safe)
        osd_id "$agent"
        if issuer osd safe-to-destroy "$agent" > /dev/null 2>&1; then echo yes; else echo no; fi
        exit 0
        ;;
      osd-purge)
        osd_id "$agent"
        issuer osd down "$agent" > /dev/null 2>&1 || true
        issuer osd purge "$agent" --yes-i-really-mean-it > /dev/null 2>&1 || refuse "osd purge failed"
        echo "[INFO] ceph osd purged osd=$agent" >&2
        exit 0
        ;;
      host-fence)
        ${lib.optionalString external ''refuse "host addresses of an external ceph cluster are unknown"''}
        host_range "$agent"
        issuer osd blocklist range add "$agent/32" > /dev/null 2>&1 || refuse "host fence failed"
        echo "[INFO] ceph host fenced address=$agent" >&2
        exit 0
        ;;
      host-unfence)
        host_range "$agent"
        issuer osd blocklist range rm "$agent/32" > /dev/null 2>&1 || refuse "host unfence failed"
        echo "[INFO] ceph host fence lifted address=$agent" >&2
        exit 0
        ;;
      host-fences)
        ${lib.optionalString external "exit 0"}
        fences=$(issuer osd blocklist ls 2> /dev/null) || refuse "blocklist unavailable"
        ${pkgs.gnused}/bin/sed -n 's/^cidr:\([0-9.]*\):0\/32 .*/\1/p' <<< "$fences"
        exit 0
        ;;
      mon-remove)
        [[ "$agent" =~ ^[a-z0-9]{1,32}$ ]] || refuse "invalid monitor name"
        issuer mon remove "$agent" > /dev/null 2>&1 || refuse "monitor removal failed"
        echo "[INFO] ceph monitor removed mon=$agent" >&2
        exit 0
        ;;
      manager-key)
        manager_client || refuse "manager client creation failed"
        issuer auth get client.${managerClient} || refuse "manager key lookup failed"
        exit 0
        ;;
    esac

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
    (lib.mkIf cfg.enable {
      users.groups.${group} = { };

      systemd = {
        services = {
          "csfx-ceph-keys@" = {
            description = "CSFX Ceph node key change";
            serviceConfig = {
              ExecStart = keyScript;
              StandardInput = "socket";
              StandardError = "journal";
            };
          };

          csfx-volume-manager = {
            path = [ pkgs.ceph-client ];
            environment.CSFX_CEPH_KEY_SOCKET = socket;
            serviceConfig.SupplementaryGroups = [ group ];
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
    (lib.mkIf (cfg.enable && external) {
      systemd.services = {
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

        csfx-volume-manager = {
          after = [ "csfx-ceph-client.service" ];
          wants = [ "csfx-ceph-client.service" ];
          environment = {
            CEPH_MON_HOSTS = cfg.ceph.monHosts;
            CEPH_CLIENT_NAME = managerClient;
            CEPH_KEYRING = "%d/ceph.keyring";
          };
          serviceConfig.LoadCredential = [ "ceph.keyring:${managerKeyring}" ];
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
