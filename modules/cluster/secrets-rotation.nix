{ pkgs, pkiClient, rootToken, publishBundle, etcdctl, runDir, paths }:

let
  jq = "${pkgs.jq}/bin/jq";
  coreutils = "${pkgs.coreutils}/bin";
  systemctl = "${pkgs.systemd}/bin/systemctl";
  bundlePath = "csfx-cluster/data/bundle";
  generationKey = "/csfx/secrets/generation";
  appliedPrefix = "/csfx/secrets/applied/";
  lockKey = "/csfx/secrets/lock";
  drainMarker = "${runDir}/draining";
  drainSeconds = 20;
  readyAttempts = 180;
  waitSeconds = 3600;

  members = ''
    applied_generation() {
      local value
      value=$(${etcdctl} get "${appliedPrefix}$1" --print-value-only)
      printf '%s' "''${value:-0}"
    }

    local_member() {
      ${etcdctl} endpoint status | ${pkgs.gawk}/bin/awk -F', ' '{ print $2 }'
    }

    pending_members() {
      local member ids
      ids=$(${etcdctl} member list | ${coreutils}/cut -d, -f1)
      for member in $ids; do
        [ "$(applied_generation "$member")" -ge "$1" ] || echo "$member"
      done
    }
  '';

  applyScript = pkgs.writeShellScript "csfx-secrets-apply" ''
    set -euo pipefail
    umask 077

    ${pkiClient}
    ${publishBundle}
    ${members}

    bundle=${runDir}/bundle.json

    field() {
      ${jq} -r --arg name "$1" '.[$name] // empty' "$bundle"
    }

    replace_file() {
      ${coreutils}/install -m "$2" -g "$3" /dev/null "$1.next"
      printf '%s' "$4" > "$1.next"
      ${coreutils}/mv "$1.next" "$1"
    }

    set_value() {
      ${pkgs.gnugrep}/bin/grep -v "^$1=" ${paths.cpEnv}.next > ${paths.cpEnv}.staging || [ $? -eq 1 ]
      if [ -n "$2" ]; then
        printf '%s=%s\n' "$1" "$2" >> ${paths.cpEnv}.staging
      fi
      ${coreutils}/mv ${paths.cpEnv}.staging ${paths.cpEnv}.next
    }

    write_environment() {
      ${pkgs.gnused}/bin/sed -E "/^DATABASE_(DIRECT_)?URL=/s|(://[^:]*:)[^@]*@|\1$(field db_password)@|" ${paths.cpEnv} > ${paths.cpEnv}.next
      set_value JWT_SECRET "$(field jwt_secret)"
      set_value JWT_SECRET_ACCEPTED "$(field jwt_secret_accepted)"
      set_value DATABASE_PASSWORD_ACCEPTED "$(field db_password_accepted)"
      set_value CSFX_SECRET_KEY "$(field secret_key)"
      ${coreutils}/mv ${paths.cpEnv}.next ${paths.cpEnv}
    }

    patroni_passwords_changed() {
      [ "$(${coreutils}/cat ${paths.superuserPasswordFile})" != "$(field patroni_superuser_password)" ] \
        || [ "$(${coreutils}/cat ${paths.replicationPasswordFile})" != "$(field patroni_replication_password)" ]
    }

    alter_patroni_roles() {
      local candidate
      for candidate in "$(${coreutils}/cat ${paths.superuserPasswordFile})" "$(field patroni_superuser_password)"; do
        if PGPASSWORD="$candidate" ${pkgs.postgresql_16}/bin/psql -1 -q -v ON_ERROR_STOP=1 -U postgres -h 127.0.0.1 postgres <<SQL
    ALTER ROLE postgres WITH PASSWORD '$(field patroni_superuser_password)';
    ALTER ROLE replicator WITH PASSWORD '$(field patroni_replication_password)';
    SQL
        then
          return 0
        fi
      done
      echo "[ERROR] patroni role passwords could not be changed" >&2
      return 1
    }

    is_database_leader() {
      ${pkgs.curl}/bin/curl -sf --max-time 5 -o /dev/null http://127.0.0.1:8008/primary
    }

    gateway_ready() {
      for _ in $(${coreutils}/seq 1 ${toString readyAttempts}); do
        if ${pkgs.curl}/bin/curl -sfk --max-time 5 -o /dev/null https://localhost:8000/api/ready; then
          return 0
        fi
        ${coreutils}/sleep 5
      done
      echo "[ERROR] gateway is not ready after the secret change" >&2
      return 1
    }

    record_bundle() {
      if [ "$(bundle_secrets | ${jq} -S .data)" = "$(${jq} -S . "$bundle")" ]; then
        bundle_digest > ${paths.bundleDigestFile}
      fi
    }

    pki_login || exit 0
    pki_bao read -format=json ${bundlePath} | ${jq} '.data.data' > "$bundle"
    generation=$(field rotation_generation)
    member=$(local_member)
    [ "''${generation:-0}" -gt "$(applied_generation "$member")" ] || exit 0

    unit=csfx-db-init.service
    if patroni_passwords_changed; then
      if is_database_leader && [ "$(pending_members "$generation")" != "$member" ]; then
        echo "[INFO] database leader waits for the other masters generation=$generation"
        exit 0
      fi
      unit=patroni.service
    fi

    echo "[INFO] applying cluster secrets generation=$generation"
    : > ${drainMarker}
    if ${systemctl} is-active --quiet csfx-keepalived.service; then
      ${coreutils}/sleep ${toString drainSeconds}
    fi
    if [ "$unit" = patroni.service ]; then
      alter_patroni_roles
      replace_file ${paths.superuserPasswordFile} 0640 patroni "$(field patroni_superuser_password)"
      replace_file ${paths.replicationPasswordFile} 0640 patroni "$(field patroni_replication_password)"
    fi
    write_environment
    replace_file ${paths.secretIdFile} 0600 root "$(field gateway_secret_id)"
    replace_file ${paths.registrySecretIdFile} 0600 root "$(field registry_secret_id)"
    replace_file ${paths.generationFile} 0600 root "$generation"

    ${systemctl} try-restart csfx-pgbouncer.service
    ${systemctl} restart "$unit"
    gateway_ready
    record_bundle
    ${etcdctl} put "${appliedPrefix}$member" "$generation" > /dev/null
    echo "[INFO] cluster secrets applied generation=$generation"
  '';

  syncScript = pkgs.writeShellScript "csfx-secrets-sync" ''
    set -euo pipefail

    ${members}

    generation=$(${etcdctl} get ${generationKey} --print-value-only 2> /dev/null) || exit 0
    [ -n "$generation" ] || exit 0
    [ "$generation" -gt "$(applied_generation "$(local_member)")" ] || exit 0
    exec ${etcdctl} lock ${lockKey} -- ${applyScript}
  '';

  rotateCommand = pkgs.writeShellScriptBin "csfx-secrets-rotate" ''
    set -euo pipefail
    umask 077

    ${pkiClient}
    ${rootToken}
    ${members}

    [ "$#" -eq 0 ] || { echo "usage: csfx-secrets-rotate" >&2; exit 64; }

    random() {
      ${pkgs.openssl}/bin/openssl rand -hex "$1"
    }

    load_bundle() {
      pki_bao read -format=json ${bundlePath} | ${jq} '.data' > "$workdir/current.json"
      generation=$(${jq} -r '.data.rotation_generation // "0"' "$workdir/current.json")
    }

    publish() {
      ${jq} --arg generation "$((generation + 1))" \
        "{options: {cas: .metadata.version}, data: (.data | $1 | .rotation_generation = \$generation)}" \
        "$workdir/current.json" > "$workdir/next.json"
      pki_bao write ${bundlePath} @"$workdir/next.json" > /dev/null
      load_bundle
    }

    wait_applied() {
      local pending previous="" deadline=$((SECONDS + ${toString waitSeconds}))
      ${etcdctl} put ${generationKey} "$generation" > /dev/null
      while :; do
        pending=$(pending_members "$generation" | ${coreutils}/paste -sd, -)
        [ -n "$pending" ] || return 0
        if [ "$pending" != "$previous" ]; then
          echo "[INFO] waiting for masters generation=$generation pending=$pending"
          previous="$pending"
        fi
        if [ "$SECONDS" -ge "$deadline" ]; then
          echo "[ERROR] masters did not apply the secrets, run the command again to continue pending=$pending" >&2
          exit 75
        fi
        ${coreutils}/sleep 5
      done
    }

    new_secret_id() {
      pki_bao write -f -field=secret_id "auth/approle/role/csfx-$1/secret-id"
    }

    retire_secret_ids() {
      local role="auth/approle/role/csfx-$1" current accessor accessors
      current=$(${jq} -j --arg name "$1_secret_id" '.data[$name]' "$workdir/current.json" \
        | pki_bao write -field=secret_id_accessor "$role/secret-id/lookup" secret_id=-)
      accessors=$(pki_bao list -format=json "$role/secret-id" | ${jq} -r '.[]')
      for accessor in $accessors; do
        [ "$accessor" = "$current" ] \
          || pki_bao write "$role/secret-id-accessor/destroy" secret_id_accessor="$accessor" > /dev/null
      done
    }

    introduce_secrets() {
      echo "[INFO] introducing new secrets next to the current ones"
      NEW_JWT=$(random 32)
      NEW_DATABASE=$(random 16)
      export NEW_JWT NEW_DATABASE
      publish '
        .secret_key = (.secret_key // .jwt_secret)
        | .jwt_secret_accepted = env.NEW_JWT
        | .db_password_accepted = env.NEW_DATABASE'
      wait_applied
    }

    switch_secrets() {
      echo "[INFO] switching to the new secrets"
      NEW_SUPERUSER=$(random 16)
      NEW_REPLICATION=$(random 16)
      NEW_GATEWAY=$(new_secret_id gateway)
      NEW_REGISTRY=$(new_secret_id registry)
      export NEW_SUPERUSER NEW_REPLICATION NEW_GATEWAY NEW_REGISTRY
      publish '
        . + {
          jwt_secret: .jwt_secret_accepted, jwt_secret_accepted: .jwt_secret,
          db_password: .db_password_accepted, db_password_accepted: .db_password,
          patroni_superuser_password: env.NEW_SUPERUSER, patroni_replication_password: env.NEW_REPLICATION,
          gateway_secret_id: env.NEW_GATEWAY, registry_secret_id: env.NEW_REGISTRY
        }'
      wait_applied
    }

    retire_secrets() {
      echo "[INFO] retiring the previous secrets"
      retire_secret_ids gateway
      retire_secret_ids registry
      publish 'del(.jwt_secret_accepted, .db_password_accepted)'
      wait_applied
    }

    root_session csfx-secrets-rotate
    workdir=$(${coreutils}/mktemp -d /run/csfx-secrets-rotate.XXXXXX)
    trap 'pki_bao token revoke -self > /dev/null 2>&1 || true; ${coreutils}/rm -rf "$workdir"' EXIT
    load_bundle
    wait_applied
    if [ "$((generation % 3))" -eq 0 ]; then
      introduce_secrets
    fi
    if [ "$((generation % 3))" -eq 1 ]; then
      switch_secrets
    fi
    retire_secrets
    ${pkgs.util-linux}/bin/logger -t csfx-audit "event=cluster.secrets.rotated generation=$generation"
    echo "[INFO] cluster secrets rotated, every user has to sign in again generation=$generation"
  '';
in
{
  inherit syncScript rotateCommand drainMarker;
}
