{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-openbao;
  socket = "/run/csfx-vault-principals.sock";
  group = "csfx-vault-principals";

  principalScript = pkgs.writeShellScript "csfx-vault-principal" ''
    set -euo pipefail
    export LC_ALL=C

    ${cfg.pkiClient}
    read -r verb resource_group vault principal scopes || true

    refuse() {
      echo "error $1"
      exit 0
    }

    uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    [[ "$resource_group" =~ $uuid ]] || refuse "invalid resource group id"
    [[ "$vault" =~ $uuid ]] || refuse "invalid vault id"
    [[ "$principal" =~ ^[A-Za-z0-9_.-]{1,63}$ ]] || refuse "invalid principal"
    role="csfx-vault-$vault-$principal"

    case "$verb" in
      apply)
        policy=""
        read -r -a requested <<< "$scopes"
        for scope in "''${requested[@]}"; do
          [[ "$scope" =~ ^[A-Za-z0-9_*-]{1,127}$ ]] || refuse "invalid scope"
          policy+="path \"csfx-kv/data/rg/$resource_group/$vault/$scope\" { capabilities = [\"read\"] }"$'\n'
        done
        [ -n "$policy" ] || refuse "no scope requested"
        pki_login || refuse "openbao login failed"
        printf '%s' "$policy" | pki_bao policy write "$role" - > /dev/null || refuse "policy change failed"
        pki_bao write "auth/approle/role/$role" token_policies="$role" token_ttl=1h token_max_ttl=24h \
          secret_id_num_uses=1 secret_id_ttl=10m > /dev/null || refuse "role change failed"
        ;;
      remove)
        pki_login || refuse "openbao login failed"
        pki_bao delete "auth/approle/role/$role" > /dev/null || refuse "role removal failed"
        pki_bao policy delete "$role" > /dev/null || refuse "policy removal failed"
        ;;
      *) refuse "unknown request" ;;
    esac

    echo "[INFO] vault principal changed verb=$verb role=$role" >&2
    echo ok
  '';
in
{
  config = lib.mkIf cfg.enable {
    users.groups.${group} = { };

    systemd = {
      services = {
        "csfx-vault-principals@" = {
          description = "CSFX vault principal change";
          environment.HOME = "/run/csfx-openbao";
          serviceConfig = {
            ExecStart = principalScript;
            StandardInput = "socket";
            StandardError = "journal";
          };
        };

        csfx-registry = {
          environment.CSFX_VAULT_PRINCIPAL_SOCKET = socket;
          serviceConfig.SupplementaryGroups = [ group ];
        };
      };

      sockets.csfx-vault-principals = {
        description = "CSFX vault principal requests";
        wantedBy = [ "sockets.target" ];
        unitConfig.ConditionPathExists = config.services.csfx-cp.controlPlaneConditions;
        socketConfig = {
          ListenStream = socket;
          SocketMode = "0660";
          SocketGroup = group;
          Accept = true;
        };
      };
    };
  };
}
