{ pkgs, lib, advertiseInterface, siteBuilderImage, file, ports }:

let
  primaryAddressScript = pkgs.writeShellScript "csfx-primary-address" ''
    set -euo pipefail

    interface=${lib.escapeShellArg (toString advertiseInterface)}
    attempts=60

    lookup() {
      if [ -n "$interface" ]; then
        ${pkgs.iproute2}/bin/ip -4 -o addr show dev "$interface" scope global 2>/dev/null \
          | ${pkgs.gawk}/bin/awk '{split($4, address, "/"); print address[1]; exit}' || true
      else
        ${pkgs.iproute2}/bin/ip -4 route get 1.1.1.1 2>/dev/null \
          | ${pkgs.gawk}/bin/awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i + 1); exit}}' || true
      fi
    }

    ip=$(lookup)
    while [ -z "$ip" ] && [ "$attempts" -gt 1 ]; do
      attempts=$((attempts - 1))
      sleep 1
      ip=$(lookup)
    done

    if [ -z "$ip" ]; then
      echo "[ERROR] could not determine the node ipv4 address" >&2
      exit 1
    fi

    printf '%s' "$ip"
  '';

  siteEnvScript = pkgs.writeShellScript "csfx-site-env" ''
    set -euo pipefail

    ip=$(${primaryAddressScript})
    edge_host="''${CSFX_VIP_ADDRESS:-$ip}"

    cat > ${file} <<EOF
    CSFX_SITE_BUILDER_IMAGE=${siteBuilderImage}
    CSFX_SITE_CALLBACK_URL=https://$ip:${toString ports.gateway}/api
    CSFX_SITE_REGISTRY=$ip:${toString ports.registry}
    CSFX_REGISTRY_MIRROR=$ip:${toString ports.mirror}
    CSFX_SITE_EDGE_URL=http://$edge_host:${toString ports.edge}
    CSFX_FUNCTION_INVOKER_URL=http://$edge_host:${toString ports.invoker}
    EOF

    echo "[INFO] site environment written ip=$ip edge_host=$edge_host"
  '';
in
siteEnvScript
