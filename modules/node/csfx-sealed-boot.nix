{ config, lib, pkgs, extendModules, ... }:

let
  cfg = config.services.csfx-sealed-boot;
  layout = import ./sealed-layout.nix;
  efiMount = config.boot.loader.efi.efiSysMountPoint;
  marker = "${efiMount}/${layout.secureBootMarker}";
  rootDevice = "/dev/disk/by-partlabel/${layout.rootPartLabel}";
  dataDevice = "/dev/disk/by-partlabel/${layout.dataPartLabel}";

  grubSystem = extendModules {
    modules = [{ services.csfx-sealed-boot.enable = lib.mkForce false; }];
  };

  installBootLoader = pkgs.writeShellScript "csfx-install-bootloader" ''
    if [ -e ${marker} ]; then
      exec ${config.boot.loader.external.installHook} "$@"
    fi
    exec ${grubSystem.config.system.build.installBootLoader} "$@"
  '';

  sealedOnly = {
    unitConfig = {
      ConditionPathExists = [ marker ];
      ConditionSecurity = [ "tpm2" ];
    };
  };

  dataUnlockScript = pkgs.writeShellScript "csfx-data-unlock" ''
    set -euo pipefail

    if [ -e /dev/mapper/${layout.dataMapper} ]; then
      exit 0
    fi
    ${pkgs.systemd}/bin/udevadm wait --timeout=60 ${dataDevice}
    ${pkgs.cryptsetup}/bin/cryptsetup open --key-file ${layout.dataKeyFile} ${dataDevice} ${layout.dataMapper}
    echo "[INFO] data partition unlocked device=${dataDevice}"
  '';
in
{
  options.services.csfx-sealed-boot = {
    enable = lib.mkEnableOption "Secure Boot through lanzaboote and tpm bound disk encryption on nodes installed with the sealed layout, grub on all others";
  };

  config = lib.mkIf cfg.enable {
    boot = {
      loader.grub.enable = lib.mkForce false;

      lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        configurationLimit = 4;
        autoGenerateKeys.enable = true;
        autoEnrollKeys = {
          enable = true;
          autoReboot = true;
        };
        measuredBoot = {
          enable = true;
          pcrs = [ 7 ];
          autoCryptenroll = {
            enable = true;
            device = rootDevice;
            autoReboot = true;
          };
        };
      };

      initrd = {
        systemd.enable = true;
        luks.devices.${layout.rootMapper} = {
          device = rootDevice;
          crypttabExtraOpts = [ "tpm2-device=auto" "nofail" ];
        };
      };
    };

    system.build.installBootLoader = lib.mkForce installBootLoader;

    systemd.services = {
      generate-sb-keys.unitConfig.ConditionPathExists = [ marker ];
      prepare-sb-auto-enroll.unitConfig.ConditionPathExists = [ marker ];
      systemd-pcrlock-make-policy = sealedOnly;
      systemd-pcrlock-secureboot-policy = sealedOnly;
      systemd-pcrlock-secureboot-authority = sealedOnly;
      auto-cryptenroll.unitConfig.ConditionPathExists = [ marker rootDevice ];

      csfx-data-unlock = {
        description = "CSFX unlock the encrypted data partition";
        wantedBy = [ "multi-user.target" ];
        before = [ "csfx-disk-setup.service" ];
        unitConfig.ConditionPathExists = layout.dataKeyFile;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = dataUnlockScript;
        };
      };

      csfx-disk-setup.after = [ "prepare-sb-auto-enroll.service" "auto-cryptenroll.service" "csfx-data-unlock.service" ];
    };
  };
}
