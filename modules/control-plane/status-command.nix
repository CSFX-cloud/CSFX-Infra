{ pkgs }:

pkgs.writeShellScriptBin "csfx-status" ''
    set -euo pipefail

    CYAN='\033[0;36m'
    GREEN='\033[0;32m'
    RED='\033[0;31m'
    YELLOW='\033[0;33m'
    RESET='\033[0m'
    BOLD='\033[1m'

    services=(
      "patroni:5432:PostgreSQL HA"
      "etcd:2379:etcd"
      "csfx-openbao:8200:OpenBao"
      "csfx-db-init::DB Init"
      "csfx-migrate::DB Migration"
      "csfx-api-gateway:8000:API Gateway"
      "csfx-dashboard:3000:Dashboard"
      "csfx-registry:8001:Registry"
      "csfx-scheduler:8002:Scheduler"
      "csfx-volume-manager:8003:Volume Manager"
      "csfx-failover-controller:8004:Failover Controller"
      "csfx-sdn-controller:8005:SDN Controller"
      "csfx-object-storage:8006:Object Storage"
      "csfx-site-builder:8007:Site Builder"
      "csfx-site-registry:5060:Site Registry"
      "csfx-agent::Agent"
      "csfx-updater::Updater"
    )

    printf "\n''${BOLD}''${CYAN}CSFX Control Plane — $(hostname)''${RESET}\n"
    printf "%-30s %-12s %-8s %s\n" "SERVICE" "STATUS" "PORT" "UPTIME"
    printf '%0.s─' {1..70}; printf '\n'

    for entry in "''${services[@]}"; do
      IFS=':' read -r svc port label <<< "$entry"

      raw=$(${pkgs.systemd}/bin/systemctl show "$svc" --property=ActiveState,SubState,ExecMainStartTimestamp 2>/dev/null || true)
      active=$(echo "$raw" | grep '^ActiveState=' | cut -d= -f2)
      sub=$(echo "$raw" | grep '^SubState=' | cut -d= -f2)
      ts=$(echo "$raw" | grep '^ExecMainStartTimestamp=' | cut -d= -f2-)

      if [ -z "$active" ]; then
        status_str="''${RED}not-found''${RESET}"
        uptime_str="-"
      elif [ "$active" = "active" ] && [ "$sub" = "running" ]; then
        status_str="''${GREEN}active''${RESET}"
        if [ -n "$ts" ] && [ "$ts" != "n/a" ]; then
          start_epoch=$(date -d "$ts" +%s 2>/dev/null || echo 0)
          now_epoch=$(date +%s)
          diff=$((now_epoch - start_epoch))
          h=$((diff / 3600)); m=$(((diff % 3600) / 60)); s=$((diff % 60))
          uptime_str=$(printf "%dh%02dm%02ds" $h $m $s)
        else
          uptime_str="-"
        fi
      elif [ "$active" = "active" ] && [ "$sub" = "exited" ]; then
        status_str="''${GREEN}done''${RESET}"
        uptime_str="-"
      elif [ "$active" = "activating" ]; then
        status_str="''${YELLOW}starting''${RESET}"
        uptime_str="-"
      elif [ "$active" = "failed" ]; then
        status_str="''${RED}failed''${RESET}"
        uptime_str="-"
      else
        status_str="''${YELLOW}$active/$sub''${RESET}"
        uptime_str="-"
      fi

      port_str="''${port:-  -  }"
      printf "%-30s %-22b %-8s %s\n" "$label ($svc)" "$status_str" "$port_str" "$uptime_str"
    done

    printf '%0.s─' {1..70}; printf '\n'
    printf "etcd: "
    if ${pkgs.curl}/bin/curl -sf http://localhost:2379/health > /dev/null 2>&1; then
      printf "''${GREEN}healthy''${RESET}\n"
    else
      printf "''${RED}unreachable''${RESET}\n"
    fi
    printf "api-gateway: "
    if ${pkgs.curl}/bin/curl -sfk https://localhost:8000/api/public-key > /dev/null 2>&1; then
      printf "''${GREEN}healthy''${RESET}\n"
    else
      printf "''${RED}unreachable''${RESET}\n"
    fi
    printf '\n'
  ''
