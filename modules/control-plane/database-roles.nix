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

    role_password() {
      local owner_password
      owner_password=$(owner_database_url | ${pkgs.gnused}/bin/sed 's|.*://[^:]*:\([^@]*\)@.*|\1|')
      printf 'csfx-db:%s:%s' "$1" "$owner_password" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1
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

    service_role_sql() {
      for role in ${roleList}; do
        password=$(role_password "$role")
        printf "SELECT 'CREATE ROLE %s' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '%s')\\gexec\n" "$role" "$role"
        printf "ALTER ROLE %s WITH LOGIN PASSWORD '%s';\n" "$role" "$password"
      done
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
