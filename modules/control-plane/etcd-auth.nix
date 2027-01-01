{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-cp;
  etcd = import ./etcd-access.nix { inherit pkgs; };
  roles = import ./etcd-roles.nix;
  inherit (etcd) directory;
  patroniPasswordFile = "${directory}/patroni-password";
  memberSocket = "/run/csfx-etcd-members.sock";
  memberGroup = "csfx-etcd-members";

  pkiScript = pkgs.writeShellScript "csfx-etcd-pki" ''
    set -euo pipefail

    openssl=${pkgs.openssl}/bin/openssl
    umask 077
    ${pkgs.coreutils}/bin/mkdir -p ${directory}
    ${pkgs.coreutils}/bin/chmod 0755 ${directory}
    cd ${directory}

    usable() {
      [ -s "$1" ] && $openssl x509 -checkend 7776000 -noout -in "$1" > /dev/null
    }

    if ! usable ca.crt || [ ! -s ca.key ]; then
      ${pkgs.coreutils}/bin/rm -f -- *.crt *.key
      $openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 7300 \
        -subj "/CN=csfx-etcd-client-ca" -addext "keyUsage=critical,keyCertSign,cRLSign" \
        -keyout ca.key -out ca.crt
    fi

    issue() {
      if usable "$1.crt" && $openssl verify -CAfile ca.crt "$1.crt" > /dev/null 2>&1; then
        return 0
      fi
      $openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
        -CA ca.crt -CAkey ca.key -subj "$2" -addext "basicConstraints=CA:FALSE" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=$3" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
        -keyout "$1.key" -out "$1.crt"
    }

    issue server /O=csfx-etcd-server serverAuth,clientAuth
    issue patroni /O=csfx-patroni clientAuth
    for user in root ${lib.concatStringsSep " " (lib.attrNames (removeAttrs roles [ "patroni" ]))}; do
      issue "$user" "/CN=$user" clientAuth
    done
    ${pkgs.coreutils}/bin/chmod 0644 ./*.crt
    ${pkgs.coreutils}/bin/chown etcd:etcd server.key

    if [ -s /etc/csfx/patroni-superuser-password ]; then
      printf 'csfx-etcd:patroni:%s' "$(${pkgs.coreutils}/bin/cat /etc/csfx/patroni-superuser-password)" \
        | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1 \
        | ${pkgs.coreutils}/bin/tr -d '\n' > ${patroniPasswordFile}
      ${pkgs.coreutils}/bin/chgrp patroni ${patroniPasswordFile}
      ${pkgs.coreutils}/bin/chmod 0640 ${patroniPasswordFile}
    fi
  '';

  sharedPrefixes = [ "/csfx/leaders/" "/csfx/ipam/" ];

  grantTarget = grant:
    if grant ? prefix then ''--prefix=true ${grant.access} "${grant.prefix}"''
    else ''${grant.access} "${grant.start}" "${grant.end}"'';

  grantCommands = user: lib.concatMapStrings
    (grant: ''
      ctl role grant-permission ${user} ${grantTarget grant} > /dev/null
    '')
    roles.${user}
  + lib.concatMapStrings
    (prefix: ''
      revoke_prefix ${user} ${prefix}
    '')
    sharedPrefixes;

  userCommands = lib.concatMapStrings
    (user: ''
      ensure_role ${user}
      ensure_user ${user}
      ${grantCommands user}
    '')
    (lib.attrNames roles);

  authScript = pkgs.writeShellScript "csfx-etcd-auth" ''
    set -euo pipefail

    ctl() {
      ${etcd.etcdctl} "$@"
    }

    listed() {
      local names
      names=$(ctl "$1" list)
      ${pkgs.gnugrep}/bin/grep -qx "$2" <<< "$names"
    }

    ensure_role() {
      listed role "$1" || ctl role add "$1" > /dev/null
    }

    ensure_user() {
      listed user "$1" || ctl user add "$1" --no-password > /dev/null
      ctl user grant-role "$1" "$1" > /dev/null
    }

    revoke_prefix() {
      local granted
      granted=$(ctl role get "$1" | ${pkgs.coreutils}/bin/tr -d '\0')
      if ${pkgs.gnugrep}/bin/grep -qF "(prefix $2)" <<< "$granted"; then
        ctl role revoke-permission "$1" --prefix=true "$2" > /dev/null
        echo "[INFO] etcd shared prefix revoked role=$1 prefix=$2"
      fi
    }

    patroni_login() {
      local password
      if [ ! -s ${patroniPasswordFile} ]; then
        echo "[ERROR] patroni password file missing path=${patroniPasswordFile}"
        return 1
      fi
      password=$(${pkgs.coreutils}/bin/cat ${patroniPasswordFile})
      if ! listed user patroni; then
        ctl user add patroni --interactive=false <<< "$password" > /dev/null
      elif auth_enabled && ! ETCDCTL_USER="patroni:$password" ctl get /service/csfx/ --limit=1 > /dev/null 2>&1; then
        ctl user passwd patroni --interactive=false <<< "$password" > /dev/null
      elif ! auth_enabled; then
        ctl user passwd patroni --interactive=false <<< "$password" > /dev/null
      fi
    }

    reconcile() {
      ensure_role root
      ensure_user root
      patroni_login
      ${userCommands}
    }

    auth_enabled() {
      local status
      status=$(ctl auth status)
      [[ "$status" == *"Authentication Status: true"* ]]
    }

    every_voter_ready() {
      local members pending
      members=$(ctl member list)
      pending=$(${pkgs.gawk}/bin/awk -F', ' '$6 == "false" && $5 !~ /^https:/ {print $1}' <<< "$members")
      if [ -n "$pending" ]; then
        echo "[INFO] etcd auth waits for masters without client tls members=''${pending//$'\n'/,}"
        return 1
      fi
    }

    reconcile
    until auth_enabled; do
      if every_voter_ready; then
        ctl auth enable > /dev/null
        echo "[INFO] etcd authentication enabled"
      else
        sleep 30
      fi
    done
  '';

  memberScript = pkgs.writeShellScript "csfx-etcd-member" ''
    set -euo pipefail

    read -r verb first second || true

    refuse() {
      echo "error $1"
      exit 0
    }

    case "$verb" in
      add)
        [[ "$first" =~ ^csfx-[0-9a-f]{8}$ ]] || refuse "invalid member name"
        [[ "$second" =~ ^https?://10\.100\.[0-9]{1,3}\.[0-9]{1,3}:2380$ ]] || refuse "invalid peer url"
        arguments=(add "$first" --learner "--peer-urls=$second" -w json)
        ;;
      list)
        arguments=(list -w json)
        ;;
      forget)
        [[ "$first" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$ ]] || refuse "invalid member name"
        echo "[INFO] patroni member key removed name=$first" >&2
        reply=$(${etcd.etcdctl} del "/service/csfx/members/$first") || refuse "delete failed"
        printf '%s\n' "$reply"
        exit 0
        ;;
      promote | remove)
        [[ "$first" =~ ^[0-9]{1,20}$ ]] || refuse "invalid member id"
        arguments=("$verb" "$(printf '%x' "$first")" -w json)
        ;;
      *) refuse "unknown request" ;;
    esac

    [ "$verb" = list ] || echo "[INFO] etcd member change verb=$verb argument=$first" >&2
    errors=$(${pkgs.coreutils}/bin/mktemp)
    if ! reply=$(${etcd.etcdctl} member "''${arguments[@]}" 2> "$errors"); then
      refuse "$(${pkgs.coreutils}/bin/tr '\n' ' ' < "$errors")"
    fi
    ${pkgs.coreutils}/bin/rm -f "$errors"
    printf '%s\n' "$reply"
  '';

  readGatewayErrors = _final: prev: {
    patroni = prev.patroni.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace patroni/dcs/etcd3.py \
          --replace-fail "data_error['grpc_code']" "data_error.get('grpc_code', data_error.get('code'))" \
          --replace-fail "    def lease_keepalive" $'    @_handle_auth_errors\n    def lease_keepalive'
      '';
    });
  };
in
{
  config = lib.mkIf cfg.enable {
    nixpkgs.overlays = [ readGatewayErrors ];

    users.groups.${memberGroup} = { };

    environment.systemPackages = [ etcd.etcdctlPackage ];

    services.etcd = {
      certFile = "${directory}/server.crt";
      keyFile = "${directory}/server.key";
      trustedCaFile = "${directory}/ca.crt";
      clientCertAuth = true;
    };

    systemd = {
      services = {
        csfx-etcd-pki = {
          description = "CSFX etcd client certificates";
          wantedBy = [ "multi-user.target" ];
          before = [ "etcd.service" "patroni.service" ];
          after = [ "csfx-mount-data.service" "csfx-setup.service" ];
          unitConfig.ConditionPathExists = cfg.controlPlaneConditions;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = pkiScript;
          };
        };

        etcd = {
          requires = [ "csfx-etcd-pki.service" ];
          after = [ "csfx-etcd-pki.service" ];
        };

        csfx-etcd-auth = {
          description = "CSFX etcd users, roles and authentication";
          wantedBy = [ "multi-user.target" ];
          after = [ "etcd.service" ];
          requires = [ "etcd.service" ];
          unitConfig = {
            ConditionPathExists = cfg.controlPlaneConditions;
            StartLimitIntervalSec = 0;
          };
          serviceConfig = {
            Type = "simple";
            ExecStart = authScript;
            Restart = "on-failure";
            RestartSec = "10s";
          };
        };

        "csfx-etcd-members@" = {
          description = "CSFX etcd membership change";
          serviceConfig = {
            ExecStart = memberScript;
            StandardInput = "socket";
            StandardError = "journal";
          };
        };

        patroni = {
          environment.PATRONI_ETCD3_PROTOCOL = "https";
          serviceConfig.LoadCredential = etcd.credentials "patroni";
        };
      };

      sockets.csfx-etcd-members = {
        description = "CSFX etcd membership requests";
        wantedBy = [ "sockets.target" ];
        unitConfig.ConditionPathExists = cfg.controlPlaneConditions;
        socketConfig = {
          ListenStream = memberSocket;
          SocketMode = "0660";
          SocketGroup = memberGroup;
          Accept = true;
        };
      };
    };
  };
}
