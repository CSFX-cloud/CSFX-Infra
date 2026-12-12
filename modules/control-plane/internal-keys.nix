{ lib }:

let
  calls = {
    api-gateway = [ "registry" "scheduler" "volume-manager" "failover-controller" "sdn-controller" "object-storage" ];
    registry = [ "scheduler" ];
    scheduler = [ "api-gateway" "object-storage" "volume-manager" ];
    failover-controller = [ "scheduler" "volume-manager" ];
    site-builder = [ "scheduler" ];
  };

  variable = direction: service:
    "CSFX_INTERNAL_KEY_${direction}_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] service)}";

  outgoing = service: map
    (receiver: { name = variable "TO" receiver; pair = "${service}>${receiver}"; })
    (calls.${service} or [ ]);

  incoming = service: map
    (caller: { name = variable "FROM" caller; pair = "${caller}>${service}"; })
    (lib.attrNames (lib.filterAttrs (_: receivers: lib.elem service receivers) calls));

  units = map (service: "csfx-${service}")
    (lib.unique (lib.attrNames calls ++ lib.concatLists (lib.attrValues calls)));
in
{
  shellCommands = { pkgs, envFile }:
    let
      block = unit:
        let
          service = lib.removePrefix "csfx-" unit;
          lines = lib.concatMapStrings
            (key: "  printf '${key.name}=%s\\n' \"$(pair_key '${key.pair}')\" >> \"$target.tmp\"\n")
            (outgoing service ++ incoming service);
        in
        "${unit})\n${lines}  ;;\n";
    in
    ''
      pair_key() {
        local master
        master=$(${pkgs.gnugrep}/bin/grep -m1 '^CSFX_INTERNAL_TOKEN=' ${envFile} | ${pkgs.coreutils}/bin/cut -d= -f2-)
        [ -n "$master" ] || return 1
        printf 'csfx-internal:%s:%s' "$1" "$master" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1
      }

      case "$1" in
      ${lib.concatMapStrings block units}
      esac
    '';
}
