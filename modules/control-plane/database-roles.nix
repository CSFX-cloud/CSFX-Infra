{ pkgs }:

let
  serviceRoles = {
    csfx-api-gateway = "csfx_gateway";
    csfx-registry = "csfx_registry";
    csfx-scheduler = "csfx_scheduler";
    csfx-volume-manager = "csfx_volume_manager";
    csfx-failover-controller = "csfx_failover_controller";
    csfx-sdn-controller = "csfx_sdn_controller";
    csfx-object-storage = "csfx_object_storage";
    csfx-site-builder = "csfx_site_builder";
  };

  roleList = builtins.concatStringsSep " " (builtins.attrValues serviceRoles);

  shellFunctions = envFile: ''
    owner_database_url() {
      ${pkgs.gnugrep}/bin/grep '^DATABASE_URL=' ${envFile} | ${pkgs.coreutils}/bin/cut -d= -f2-
    }

    owner_password() {
      owner_database_url | ${pkgs.gnused}/bin/sed 's|.*://[^:]*:\([^@]*\)@.*|\1|'
    }

    database_passwords() {
      owner_password
      ${pkgs.gnused}/bin/sed -n 's/^DATABASE_PASSWORD_ACCEPTED=//p' ${envFile}
    }

    role_password() {
      printf 'csfx-db:%s:%s' "$1" "$2" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1
    }

    login_role() {
      printf '%s_%s' "$1" "$(printf 'csfx-db-login:%s' "$2" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -c1-8)"
    }

    service_logins() {
      local role password
      for password in $(database_passwords); do
        for role in ${roleList}; do
          printf '%s %s %s\n' "$role" "$(login_role "$role" "$password")" "$(role_password "$role" "$password")"
        done
      done
    }
  '';
in
{
  inherit serviceRoles roleList shellFunctions;

  initScript = envFile: pkgs.writeShellScript "csfx-db-init" ''
    set -euo pipefail

    PSQL="${pkgs.postgresql_16}/bin/psql"
    PGPASSWORD=$(cat /etc/csfx/patroni-superuser-password)
    export PGPASSWORD

    until [ "$("$PSQL" -U postgres -h 127.0.0.1 -tAc "SELECT NOT pg_is_in_recovery()" postgres 2>/dev/null)" = "t" ]; do
      sleep 2
    done

    DB_PASS=$(echo "$DATABASE_URL" | sed 's|.*://[^:]*:\([^@]*\)@.*|\1|')
    ${shellFunctions envFile}

    login_sql() {
      printf "SELECT 'CREATE ROLE %s' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '%s')\\gexec\n" "$1" "$1"
      printf "ALTER ROLE %s WITH LOGIN PASSWORD '%s';\n" "$1" "$2"
    }

    service_role_sql() {
      local role login password active=""
      for role in ${roleList}; do
        login_sql "$role" "$(role_password "$role" "$DB_PASS")"
      done
      while read -r role login password; do
        login_sql "$login" "$password"
        printf 'GRANT %s TO %s;\nALTER ROLE %s SET role = %s;\n' "$role" "$login" "$login" "$role"
        active="''${active:+$active,}'$login'"
      done < <(service_logins)
      printf "SELECT format('DROP ROLE %%I', rolname) FROM pg_roles WHERE rolname ~ '^(%s)_[0-9a-f]{8}\$' AND rolname NOT IN (%s)\\gexec\n" \
        "${builtins.concatStringsSep "|" (builtins.attrValues serviceRoles)}" "$active"
    }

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

      service_role_sql | "$PSQL" -v ON_ERROR_STOP=1 -U postgres -h 127.0.0.1 postgres || return 1

      "$PSQL" -v ON_ERROR_STOP=1 -U postgres -h 127.0.0.1 csfx <<SQL
    GRANT ALL ON SCHEMA public TO csfx;
    ALTER SCHEMA public OWNER TO csfx;
    SQL
    }

    until init_database; do
      sleep 2
    done
  '';
}
