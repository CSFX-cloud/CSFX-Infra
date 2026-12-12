{ pkgs, lib, envFile, databaseRoles }:

let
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
    "ETCD_ENDPOINTS"
  ];

  scopedEnvDir = "/run/csfx-env";

  internalKeys = import ./internal-keys.nix { inherit lib; };

  scopedEnvScript = pkgs.writeShellScript "csfx-scoped-env" ''
    set -euo pipefail

    target=${scopedEnvDir}/$1.env
    umask 0077
    ${pkgs.coreutils}/bin/mkdir -p ${scopedEnvDir}
    ${pkgs.gnugrep}/bin/grep -Ev "^($2)=" ${envFile} > "$target.tmp" || [ $? -eq 1 ]
    ${databaseRoles.shellFunctions envFile}
    if [ -n "''${3:-}" ]; then
      url=$(owner_database_url)
      password=$(role_password "$3")
      printf 'DATABASE_URL=postgres://%s:%s@%s\n' "$3" "$password" "''${url#*@}" >> "$target.tmp"
    fi
    ${internalKeys.shellCommands { inherit pkgs envFile; }}
    ${pkgs.coreutils}/bin/mv "$target.tmp" "$target"
  '';

  scopedEnv = name: secrets:
    let
      role = databaseRoles.serviceRoles.${name} or "";
      kept = if role == "" then secrets else lib.remove "DATABASE_URL" secrets;
    in {
    ExecStartPre = [ "+${scopedEnvScript} ${name} '${lib.concatStringsSep "|" (lib.subtractLists kept secretKeys)}' ${role}" ];
    EnvironmentFile = [ "-${scopedEnvDir}/${name}.env" ];
  };
in
scopedEnv
