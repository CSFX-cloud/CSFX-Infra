{ config, lib, pkgs, versions, ... }:

let
  cfg = config.services.csfx-console;
  gateway = "${config.services.csfx-cp.gatewayPackage}/bin/api-gateway";

  diagnosticUnits = [
    "csfx-join-apply"
    "csfx-master-join"
    "csfx-agent"
    "csfx-cluster-env"
    "etcd"
    "patroni"
    "csfx-haproxy"
    "csfx-db-init"
    "csfx-migrate"
    "csfx-openbao"
    "csfx-openbao-init"
    "csfx-registry"
    "csfx-api-gateway"
  ];

  diagnosticHelperCases = ''
    pin-configured)
      exec ${pkgs.coreutils}/bin/test -s /var/lib/csfx-cp/console-pin.json
      ;;
    diagnose-summary)
      printf 'Failed units:\n'
      ${pkgs.systemd}/bin/systemctl --failed --no-legend --plain || true
      printf '\nMarkers:\n'
      for marker in worker master-join-pending master-join-promote agent-join.env; do
        if [ -e "/etc/csfx/$marker" ]; then state=present; else state=absent; fi
        printf '  %-22s %s\n' "$marker" "$state"
      done
      printf '\nOpenBao material:\n'
      for file in /etc/csfx/ca.crt /etc/csfx/openbao-init.json /etc/csfx/openbao-*-client.crt; do
        if [ -s "$file" ]; then state=present; elif [ -e "$file" ]; then state=empty; else state=absent; fi
        printf '  %-40s %s\n' "$file" "$state"
      done
      printf '\nAgent registration:\n'
      ${pkgs.jq}/bin/jq -r '"  id " + .agent_id + "\n  gateway " + .gateway_url' \
        /var/lib/csfx-agent/config.json 2>/dev/null || printf '  not registered\n'
      printf '\nUnits:\n'
      for unit in ${lib.escapeShellArgs diagnosticUnits}; do
        printf '  %-22s %s\n' "$unit" "$(${pkgs.systemd}/bin/systemctl is-active "$unit" 2>&1)"
      done
      ;;
    diagnose-unit)
      case "''${2:-}" in
        ${lib.concatStringsSep "|" diagnosticUnits})
          exec ${pkgs.systemd}/bin/journalctl -b --no-pager -o cat -n 40 -u "$2"
          ;;
        *)
          echo "[ERROR] unit not allowed unit=''${2:-}" >&2
          exit 64
          ;;
      esac
      ;;
  '';

  diagnosticMenuFunction = ''
    diagnostics() {
      local units=(${lib.escapeShellArgs diagnosticUnits}) choice index unit
      if $SUDO $HELPER pin-configured; then
        authenticate || return 0
      fi
      log "event=console.diagnostics"
      while true; do
        clear_screen
        $SUDO $HELPER diagnose-summary
        printf '\nLogs of a unit:\n'
        index=1
        for unit in "''${units[@]}"; do
          printf '  %2d  %s\n' "$index" "$unit"
          index=$((index + 1))
        done
        read -r -p 'Number, empty to leave: ' choice
        [ -n "$choice" ] || return 0
        [[ "$choice" =~ ^[0-9]+$ ]] || continue
        unit=''${units[$((choice - 1))]:-}
        [ -n "$unit" ] || continue
        clear_screen
        $SUDO $HELPER diagnose-unit "$unit" || true
        pause
      done
    }
  '';

  logoFile = pkgs.writeText "csfx-logo" ''
     ██████╗███████╗███████╗██╗  ██╗
    ██╔════╝██╔════╝██╔════╝╚██╗██╔╝
    ██║     ███████╗█████╗   ╚███╔╝
    ██║     ╚════██║██╔══╝   ██╔██╗
    ╚██████╗███████║██║     ██╔╝ ██╗
     ╚═════╝╚══════╝╚═╝     ╚═╝  ╚═╝
  '';

  helper = pkgs.writeShellScript "csfx-console-helper" ''
        set -euo pipefail

        case "''${1:-}" in
          console-auth|console-pin-change|console-pin-init|reset-admin|ssh-disable)
            set -a
            . ${config.services.csfx-cp.envFile}
            set +a
            command="--$1"
            shift
            exec ${gateway} "$command" "$@"
            ;;
    ${lib.optionalString cfg.diagnostics diagnosticHelperCases}      setup-code)
            exec ${pkgs.coreutils}/bin/cat /run/csfx/setup-code
            ;;
          ssh-approver|ssh-sudo-key)
            command="/run/current-system/sw/bin/csfx-$1"
            shift
            exec "$command" "$@"
            ;;
          reboot)
            exec ${pkgs.systemd}/bin/systemctl reboot
            ;;
          poweroff)
            exec ${pkgs.systemd}/bin/systemctl poweroff
            ;;
          *)
            echo "[ERROR] unsupported helper command command=''${1:-}" >&2
            exit 64
            ;;
        esac
  '';

  menu = (pkgs.writeShellScriptBin "csfx-console-menu" ''
        trap "" INT TSTP QUIT

        CURL=${pkgs.curl}/bin/curl
        JQ=${pkgs.jq}/bin/jq
        SUDO=/run/wrappers/bin/sudo
        HELPER=${helper}
        LOGGER=${pkgs.util-linux}/bin/logger
        MIN_PIN_LENGTH=8

        log() {
          $LOGGER -t csfx-console "$*"
        }

        clear_screen() {
          printf '\033[2J\033[H'
        }

        primary_ip() {
          ${pkgs.iproute2}/bin/ip -4 addr show scope global 2>/dev/null \
            | ${pkgs.gnugrep}/bin/grep -oP '(?<=inet\s)\d+(\.\d+){3}' \
            | ${pkgs.coreutils}/bin/head -1
        }

        pause() {
          printf '\nPress ENTER to continue.'
          read -r _
        }

        confirm() {
          local answer
          read -r -p 'Type YES to confirm: ' answer
          [ "$answer" = "YES" ]
        }

        draw_header() {
          clear_screen
          ${pkgs.coreutils}/bin/cat ${logoFile}
          printf 'CSFX Node -- v%s\n' '${versions.csfx.version}'
          printf 'IP: %s\n\n' "''${1:-unknown}"
        }

        draw_state() {
          local state="$1" status="$2" ip="$3"
          case "$state" in
            setup_required)
              printf 'Setup required.\n\n'
              printf 'Open:         https://%s:8000/setup\n' "$ip"
              printf 'Setup code:   %s\n\n' "$($SUDO $HELPER setup-code)"
              printf 'CA fingerprint (SHA-256), compare with the browser warning:\n%s\n' \
                "$(printf '%s' "$status" | $JQ -r '.ca_fingerprint // "unavailable"')"
              printf '\nTo join an existing cluster instead, choose the join option on the setup page.\n'
              ;;
            ready)
              printf 'Web UI: https://%s:8000\n\nPress ENTER for the console menu.\n' "$ip"
              ;;
            worker)
              printf 'Worker node. Managed from the cluster web UI.\n'
              printf 'Agent: %s\n' "$(${pkgs.systemd}/bin/systemctl is-active csfx-agent.service)"
              ;;
            *)
              if [ -z "$ip" ]; then
                printf 'No network address. Check cable and DHCP.\n'
                ${pkgs.iproute2}/bin/ip -br link 2>/dev/null
              else
                printf 'CSFX is starting. This can take a few minutes.\n'
              fi
              ;;
          esac
        }

        read_new_pin() {
          local -n result=$1
          local first second
          read -r -s -p "New console PIN (min $MIN_PIN_LENGTH characters): " first
          printf '\n'
          read -r -s -p 'Repeat PIN: ' second
          printf '\n'
          if [ "$first" != "$second" ] || [ "''${#first}" -lt "$MIN_PIN_LENGTH" ]; then
            printf 'PINs differ or are too short.\n'
            return 1
          fi
          result=$first
        }

        show_recovery_key() {
          local key
          key=$(printf '%s' "$1" | ${pkgs.gnused}/bin/sed -n 's/^recovery_key=//p')
          printf '\nRecovery key, shown once. Store it offline:\n\n  %s\n' "$key"
          pause
        }

        provision_pin() {
          local email password pin output
          printf 'No console PIN is set. Authenticate as a cluster admin to set one.\n'
          read -r -p 'Admin email: ' email
          read -r -s -p 'Admin password: ' password
          printf '\n'
          read_new_pin pin || return 1
          if ! output=$(printf '%s\n%s\n%s\n' "$email" "$password" "$pin" | $SUDO $HELPER console-pin-init 2>&1); then
            printf 'Failed: %s\n' "$output"
            return 1
          fi
          log "event=console.pin_provisioned"
          show_recovery_key "$output"
        }

        authenticate() {
          local pin output code
          printf '\nConsole PIN or recovery key: '
          read -r -s pin
          printf '\n'
          output=$(printf '%s\n' "$pin" | $SUDO $HELPER console-auth 2>&1)
          code=$?
          case $code in
            0) return 0 ;;
            2) printf '%s\n' "$output" ;;
            3) provision_pin && return 0 ;;
            *) log "event=console.pin_failed"; printf 'Rejected.\n' ;;
          esac
          sleep 2
          return 1
        }

        reset_admin() {
          local email output
          printf 'Admin accounts:\n'
          $SUDO $HELPER reset-admin | ${pkgs.gnused}/bin/sed 's/^admin=/  /'
          read -r -p 'Email to reset (empty to cancel): ' email
          [ -n "$email" ] || return 0
          if ! output=$($SUDO $HELPER reset-admin "$email" 2>&1); then
            printf 'Failed: %s\n' "$output"
            pause
            return 0
          fi
          log "event=console.admin_reset user=$email"
          printf 'Temporary password: %s\n' \
            "$(printf '%s' "$output" | ${pkgs.gnused}/bin/sed -n 's/^temporary_password=//p')"
          printf 'The user must change it at next login. Two-factor was disabled.\n'
          pause
        }

        disable_ssh() {
          if confirm && $SUDO $HELPER ssh-disable; then
            log "event=console.ssh_disabled"
            printf 'SSH access disabled for the whole cluster.\n'
          fi
          pause
        }

        change_pin() {
          local current new output
          read -r -s -p 'Current PIN or recovery key: ' current
          printf '\n'
          read_new_pin new || { pause; return 0; }
          if ! output=$(printf '%s\n%s\n' "$current" "$new" | $SUDO $HELPER console-pin-change 2>&1); then
            printf 'Failed: %s\n' "$output"
            pause
            return 0
          fi
          log "event=console.pin_changed"
          show_recovery_key "$output"
        }

        add_ssh_key() {
          local command="$1" name="$2" key file
          read -r -p 'Public key (type and base64 text): ' key
          file=$(${pkgs.coreutils}/bin/mktemp)
          printf '%s\n' "$key" > "$file"
          if ${pkgs.openssh}/bin/ssh-keygen -l -f "$file"; then
            printf 'Compare the fingerprint with ssh-keygen -l on the owner machine.\n'
            confirm && $SUDO $HELPER "$command" add "$name" "$file"
          fi
          ${pkgs.coreutils}/bin/rm -f "$file"
        }

        manage_ssh_keys() {
          local command="$1" action name
          clear_screen
          printf 'Registered keys:\n'
          if $SUDO $HELPER "$command" list; then
            read -r -p 'add or remove (empty to leave): ' action
            [ -n "$action" ] || return 0
            read -r -p 'Name: ' name
            case "$action" in
              add) add_ssh_key "$command" "$name" ;;
              remove) if confirm; then $SUDO $HELPER "$command" remove "$name"; fi ;;
            esac
          fi
          pause
        }

    ${lib.optionalString cfg.diagnostics diagnosticMenuFunction}
        run_console() {
          local choice
          authenticate || return 0
          log "event=console.login"
          while true; do
            clear_screen
            printf 'CSFX console\n\n'
            printf '  1  Service status\n'
            printf '  2  Reset admin password\n'
            printf '  3  Disable SSH access\n'
            printf '  4  Change console PIN\n'
            printf '  5  Reboot\n'
            printf '  6  Shut down\n'
            printf '  7  SSH approver keys\n'
            printf '  8  SSH sudo keys\n'
            printf '  0  Lock console\n\n'
            read -r -p 'Select: ' choice
            case "$choice" in
              1) /run/current-system/sw/bin/csfx-status; pause ;;
              2) reset_admin ;;
              3) disable_ssh ;;
              4) change_pin ;;
              5) if confirm; then $SUDO $HELPER reboot; fi ;;
              6) if confirm; then $SUDO $HELPER poweroff; fi ;;
              7) manage_ssh_keys ssh-approver ;;
              8) manage_ssh_keys ssh-sudo-key ;;
              0) return 0 ;;
            esac
          done
        }

        while true; do
          ip=$(primary_ip)
          status=$($CURL -sk --max-time 3 https://localhost:8000/api/setup/status 2>/dev/null)
          state=$(printf '%s' "$status" | $JQ -r '.state // empty' 2>/dev/null)
          [ -e ${config.services.csfx-cp.workerMarker} ] && state=worker
          draw_header "$ip"
          draw_state "$state" "$status" "$ip"
    ${lib.optionalString cfg.diagnostics "      printf '\\nPress D for diagnostics.\\n'\n"}      if read -r -t 10 -s -n 1 key; then
            case "$key" in
    ${lib.optionalString cfg.diagnostics "          d|D) diagnostics ;;\n"}          *) [ "$state" != "ready" ] || run_console ;;
            esac
          fi
        done
  '') // { shellPath = "/bin/csfx-console-menu"; };
in
{
  options.services.csfx-console = {
    enable = lib.mkEnableOption "CSFX restricted local console";

    diagnostics = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Read only diagnostics screen on the console, set to false to remove it";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.csfx-console = { };

    users.users.csfx-console = {
      isNormalUser = true;
      group = "csfx-console";
      createHome = false;
      home = "/var/empty";
      hashedPassword = "!";
      shell = menu;
    };

    environment.shells = [ menu ];

    security.sudo.extraRules = [{
      users = [ "csfx-console" ];
      commands = [{ command = "${helper}"; options = [ "NOPASSWD" ]; }];
    }];

    boot.kernelParams = [ "console=ttyS0,115200" "console=tty0" ];

    console = {
      packages = [ pkgs.terminus_font ];
      font = "ter-v16n";
      earlySetup = true;
    };

    services.getty.autologinUser = "csfx-console";
    services.getty.helpLine = lib.mkForce "";
  };
}
