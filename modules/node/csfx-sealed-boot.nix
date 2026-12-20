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

  enrollState = "csfx-tpm-enroll";
  initrdSystemd = config.boot.initrd.systemd.package;
  findmnt = "${pkgs.util-linux}/bin/findmnt";
  pcrExtend = "${initrdSystemd}/lib/systemd/systemd-pcrextend";

  beforeSwitchRoot = {
    requiredBy = [ "initrd-switch-root.target" "initrd-find-nixos-closure.service" "initrd-nixos-activation.service" ];
    before = [ "initrd-switch-root.target" "initrd-switch-root.service" "initrd-parse-etc.service" "initrd-find-nixos-closure.service" "initrd-nixos-activation.service" ];
    after = [ "sysroot.mount" ];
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
      loader.systemd-boot.editor = false;

      lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        configurationLimit = 4;
        autoGenerateKeys.enable = true;
        autoEnrollKeys = {
          enable = true;
          autoReboot = true;
        };
      };

      initrd = {
        systemd.enable = true;
        luks.devices.${layout.rootMapper} = {
          device = rootDevice;
          crypttabExtraOpts = [ "tpm2-device=auto" "nofail" ];
        };
        systemd = {
          storePaths = [ findmnt pcrExtend ];
          services = {
            csfx-root-guard = beforeSwitchRoot // {
              description = "CSFX verify the root filesystem is the unlocked disk";
              requiredBy = beforeSwitchRoot.requiredBy ++ [ "initrd.target" ];
              before = beforeSwitchRoot.before ++ [ "initrd.target" ];
              unitConfig = {
                DefaultDependencies = false;
                FailureAction = "poweroff-force";
              };
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                StandardOutput = "journal+console";
                TimeoutStartSec = "infinity";
              };
              script = ''
                udevadm settle
                if [ ! -e ${rootDevice} ]; then
                  exit 0
                fi
                while [ ! -e /dev/mapper/${layout.rootMapper} ]; do
                  sleep 1
                done
                source="$(${findmnt} -no SOURCE /sysroot)"
                if [ "$(readlink -f "$source")" != "$(readlink -f /dev/mapper/${layout.rootMapper})" ]; then
                  echo "[ERROR] root filesystem is not the unlocked disk, powering off source=$source"
                  exit 1
                fi
              '';
            };
            csfx-pcr-lock = beforeSwitchRoot // {
              after = beforeSwitchRoot.after ++ [ "csfx-root-guard.service" ];
              description = "CSFX close the tpm disk key for the running system";
              unitConfig = {
                DefaultDependencies = false;
                ConditionSecurity = [ "uefi-secureboot" "tpm2" ];
                FailureAction = "poweroff-force";
              };
              environment.SYSTEMD_FORCE_MEASURE = "1";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                StandardOutput = "journal+console";
                ExecStart = "${pcrExtend} --pcr=15 csfx-leave-initrd";
              };
            };
          };
        };
      };
    };

    system.build.installBootLoader = lib.mkForce installBootLoader;

    systemd.services = {
      growpart.unitConfig.ConditionPathExists = "!${rootDevice}";
      generate-sb-keys.unitConfig.ConditionPathExists = [ marker ];
      prepare-sb-auto-enroll = {
        unitConfig.ConditionPathExists = [ marker ];
        script = lib.mkForce ''
          ${pkgs.sbctl}/bin/sbctl enroll-keys --export auth --microsoft
          ${config.boot.loader.external.installHook}
          mkdir -p ${efiMount}/loader/keys/auto
          install {PK,KEK,db}.auth ${efiMount}/loader/keys/auto/
        '';
      };

      csfx-tpm-enroll = {
        description = "CSFX bind the root disk key to the secure boot state";
        wantedBy = [ "multi-user.target" ];
        unitConfig = {
          ConditionPathExists = [ marker rootDevice "!/var/lib/${enrollState}/pcr7" ];
          ConditionSecurity = [ "uefi-secureboot" "tpm2" ];
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = enrollState;
          ExecStart = "${config.systemd.package}/bin/systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --unlock-tpm2-device=auto --tpm2-pcrs=7+15:sha256=0000000000000000000000000000000000000000000000000000000000000000 ${rootDevice}";
          ExecStartPost = "${pkgs.coreutils}/bin/touch /var/lib/${enrollState}/pcr7";
        };
      };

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

      csfx-disk-setup.after = [ "prepare-sb-auto-enroll.service" "csfx-tpm-enroll.service" "csfx-data-unlock.service" ];
    };
  };
}
