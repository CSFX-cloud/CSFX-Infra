{ config, lib, pkgs, installedSystem, ... }:

let
  cfg = config.services.csfx-autoinstall;
  layout = import ./sealed-layout.nix;

  parted = "${pkgs.parted}/bin/parted";
  partprobe = "${pkgs.parted}/bin/partprobe";
  udevadm = "${pkgs.systemd}/bin/udevadm";
  mkfsVfat = "${pkgs.dosfstools}/bin/mkfs.vfat";
  mkfsExt4 = "${pkgs.e2fsprogs}/bin/mkfs.ext4";
  nixosInstall = "${pkgs.nixos-install-tools}/bin/nixos-install";
  mount = "${pkgs.util-linux}/bin/mount";
  mkdir = "${pkgs.coreutils}/bin/mkdir";
  sleep = "${pkgs.coreutils}/bin/sleep";
  whiptail = "${pkgs.newt}/bin/whiptail";
  cryptsetup = "${pkgs.cryptsetup}/bin/cryptsetup";
  cryptenroll = "${pkgs.systemd}/bin/systemd-cryptenroll";

  installScript = pkgs.writeShellScript "csfx-autoinstall" ''
    set -euo pipefail

    DISK="${cfg.disk}"
    TOPLEVEL="${installedSystem.config.system.build.toplevel}"

    list_candidates() {
      for candidate in /dev/vda /dev/nvme0n1 /dev/nvme1n1 /dev/sda /dev/sdb /dev/sdc /dev/xvda; do
        if [ ! -b "$candidate" ]; then
          continue
        fi
        DEVNAME="$(${pkgs.coreutils}/bin/basename "$candidate")"
        REMOVABLE="/sys/block/''${DEVNAME}/removable"
        if [ -f "$REMOVABLE" ] && [ "$(cat "$REMOVABLE")" = "1" ]; then
          echo "[INFO] skipping removable device=$candidate" >&2
          continue
        fi
        CDROM="/sys/block/''${DEVNAME}/device/type"
        if [ -f "$CDROM" ] && [ "$(cat "$CDROM")" = "5" ]; then
          echo "[INFO] skipping cdrom device=$candidate" >&2
          continue
        fi
        echo "$candidate"
      done
    }

    select_disk() {
      local choice index=1
      echo ""
      echo "CSFX installer: every disk listed below will lose all data once selected."
      for candidate in "$@"; do
        echo "  [$index] $candidate"
        lsblk -dno SIZE,MODEL "$candidate" | sed 's/^/        /'
        lsblk -no NAME,FSTYPE,LABEL "$candidate" | tail -n +2 | sed 's/^/        /'
        index=$((index + 1))
      done
      choice=1
      if [ "$#" -gt 1 ]; then
        read -r -p "Select target disk number: " choice 2> /dev/tty
      fi
      case "$choice" in
        ""|*[!0-9]*) echo "[ERROR] invalid selection"; exit 1 ;;
      esac
      DISK="$(printf '%s\n' "$@" | sed -n "''${choice}p")"
      if [ -z "$DISK" ]; then
        echo "[ERROR] invalid selection"
        exit 1
      fi
      if ! ${whiptail} --title "CSFX installer" --defaultno --yesno "Erase $DISK and install CSFX?\n\nAll data on this disk will be lost." 10 60 > /dev/tty; then
        echo "[ERROR] installation aborted by user disk=''${DISK}"
        exit 1
      fi
    }

    encrypt_partitions() {
      KEY_DIR="$(${pkgs.coreutils}/bin/mktemp -d)"
      ${pkgs.coreutils}/bin/head -c 64 /dev/urandom > "$KEY_DIR/root.key"
      ${pkgs.coreutils}/bin/head -c 64 /dev/urandom > "$KEY_DIR/data.key"

      ${cryptsetup} luksFormat --type luks2 --batch-mode --key-file "$KEY_DIR/root.key" "''${PART}3"
      ${cryptenroll} --unlock-key-file="$KEY_DIR/root.key" --tpm2-device=auto --tpm2-pcrs= "''${PART}3"
      RECOVERY_KEY="$(${cryptenroll} --unlock-key-file="$KEY_DIR/root.key" --recovery-key "''${PART}3" 2> /dev/null)"
      if [ -z "$RECOVERY_KEY" ]; then
        echo "[ERROR] recovery key enrollment failed disk=''${DISK}"
        exit 1
      fi
      ${cryptsetup} open --key-file "$KEY_DIR/root.key" "''${PART}3" ${layout.rootMapper}
      ${cryptsetup} luksRemoveKey --batch-mode "''${PART}3" "$KEY_DIR/root.key"

      ${cryptsetup} luksFormat --type luks2 --batch-mode --key-file "$KEY_DIR/data.key" "''${PART}4"
      ${cryptsetup} open --key-file "$KEY_DIR/data.key" "''${PART}4" ${layout.dataMapper}

      ROOT_DEV=/dev/mapper/${layout.rootMapper}
      DATA_DEV=/dev/mapper/${layout.dataMapper}
      echo "[INFO] partitions encrypted root=tpm2 data=keyfile disk=''${DISK}"
    }

    show_recovery_key() {
      if grep -qw 'csfx.autoinstall=yes' /proc/cmdline; then
        echo "[WARN] root partition recovery key, store it offline recovery_key=''${RECOVERY_KEY}"
        return 0
      fi
      ${whiptail} --title "CSFX installer" --msgbox "Recovery key for the encrypted root partition:\n\n''${RECOVERY_KEY}\n\nStore it offline. It unlocks the node when the TPM refuses to." 14 76 > /dev/tty
    }

    if [ "$DISK" = "auto" ]; then
      mapfile -t CANDIDATES < <(list_candidates)
    else
      CANDIDATES=("$DISK")
    fi

    if [ "''${#CANDIDATES[@]}" -eq 0 ]; then
      echo "[ERROR] no target disk found"
      exit 1
    fi

    if grep -qw 'csfx.autoinstall=yes' /proc/cmdline; then
      DISK="''${CANDIDATES[0]}"
      echo "[WARN] unattended install selected by kernel parameter disk=''${DISK}"
    else
      select_disk "''${CANDIDATES[@]}"
    fi

    if [ -d /sys/firmware/efi/efivars ]; then
      EFI=1
    else
      EFI=0
    fi

    SETUP_MODE=0
    SETUP_MODE_VAR=/sys/firmware/efi/efivars/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c
    if [ -r "$SETUP_MODE_VAR" ]; then
      SETUP_MODE="$(${pkgs.coreutils}/bin/od -An -t u1 -j 4 -N 1 "$SETUP_MODE_VAR" | ${pkgs.coreutils}/bin/tr -d ' ')"
    fi

    if [ "$EFI" = "1" ] && [ "$SETUP_MODE" != "1" ]; then
      echo "[WARN] firmware is not in secure boot setup mode, installing without secure boot and disk encryption disk=''${DISK}"
      if ! grep -qw 'csfx.autoinstall=yes' /proc/cmdline \
        && ! ${whiptail} --title "CSFX installer" --yesno "The firmware is not in Secure Boot setup mode.\n\nThis node will be installed without Secure Boot and without disk encryption. Choose No to stop, enable setup mode in the firmware and start again." 13 70 > /dev/tty; then
        echo "[ERROR] installation aborted by user disk=''${DISK}"
        exit 1
      fi
    fi

    KEY_CAN_BE_SHOWN=1
    if grep -qw 'csfx.autoinstall=yes' /proc/cmdline && ! grep -qw 'csfx.encrypt=yes' /proc/cmdline; then
      KEY_CAN_BE_SHOWN=0
      echo "[WARN] unattended install without csfx.encrypt=yes, nobody would see the recovery key disk=''${DISK}"
    fi

    if [ "$SETUP_MODE" = "1" ] && [ "$KEY_CAN_BE_SHOWN" = "1" ] && [ -e /dev/tpmrm0 ]; then
      SEALED=1
      ROOT_NAME="${layout.rootPartLabel}"
      DATA_NAME="${layout.dataPartLabel}"
    else
      SEALED=0
      ROOT_NAME=primary
      DATA_NAME=primary
      echo "[WARN] no tpm2 in setup mode, root and data partitions stay unencrypted disk=''${DISK} efi=''${EFI}"
    fi

    echo "[INFO] starting autoinstall disk=''${DISK} efi=''${EFI} sealed=''${SEALED}"

    ${parted} -s "$DISK" mklabel gpt
    ${parted} -s "$DISK" mkpart bios-boot 1MiB 2MiB
    ${parted} -s "$DISK" set 1 bios_grub on
    ${parted} -s "$DISK" mkpart ESP fat32 2MiB 514MiB
    ${parted} -s "$DISK" set 2 esp on
    ${parted} -s "$DISK" mkpart "$ROOT_NAME" ext4 514MiB 20GiB
    ${parted} -s "$DISK" mkpart "$DATA_NAME" ext4 20GiB 100%

    ${partprobe} "$DISK"
    ${udevadm} settle --timeout=15

    case "$DISK" in
      /dev/nvme*|/dev/mmcblk*) PART="''${DISK}p" ;;
      *) PART="$DISK" ;;
    esac

    WAIT=0
    while [ ! -b "''${PART}4" ] && [ "$WAIT" -lt 30 ]; do
      ${sleep} 1
      WAIT=$((WAIT + 1))
    done

    if [ ! -b "''${PART}4" ]; then
      echo "[ERROR] partition nodes did not appear disk=''${DISK}"
      exit 1
    fi

    ROOT_DEV="''${PART}3"
    DATA_DEV="''${PART}4"
    if [ "$SEALED" = "1" ]; then
      encrypt_partitions
    fi

    ${mkfsVfat} -n boot "''${PART}2"
    ${mkfsExt4} -L nixos "$ROOT_DEV"
    ${mkfsExt4} -L csfx-data "$DATA_DEV"

    ${udevadm} settle --timeout=10

    echo "[INFO] partitions formatted disk=''${DISK}"

    ${mkdir} -p /mnt
    ${mount} "$ROOT_DEV" /mnt
    ${mkdir} -p /mnt/boot
    ${mount} "''${PART}2" /mnt/boot

    if [ "$SEALED" = "1" ]; then
      ${pkgs.coreutils}/bin/install -d -m 0755 /mnt/etc/csfx
      ${pkgs.coreutils}/bin/install -m 0400 "$KEY_DIR/data.key" /mnt${layout.dataKeyFile}
    fi
    if [ "$SETUP_MODE" = "1" ]; then
      ${pkgs.coreutils}/bin/touch /mnt/boot/${layout.secureBootMarker}
    fi

    echo "[INFO] mounts ready target=/mnt"

    if [ "$EFI" = "0" ]; then
      echo "[INFO] BIOS mode: embedding GRUB i386-pc before nixos-install disk=''${DISK}"
      ${pkgs.grub2}/bin/grub-install \
        --boot-directory=/mnt/boot \
        --target=i386-pc \
        --directory="${pkgs.grub2}/lib/grub/i386-pc" \
        --recheck \
        "$DISK"
    fi

    ${nixosInstall} \
      --system "$TOPLEVEL" \
      --no-root-password \
      --no-channel-copy \
      --root /mnt

    if [ "$EFI" = "0" ]; then
      echo "[INFO] BIOS mode: re-embedding GRUB after nixos-install disk=''${DISK}"
      ${pkgs.grub2}/bin/grub-install \
        --boot-directory=/mnt/boot \
        --target=i386-pc \
        --directory="${pkgs.grub2}/lib/grub/i386-pc" \
        --recheck \
        "$DISK"
    fi

    echo "[INFO] verifying install"
    ${pkgs.util-linux}/bin/lsblk -o NAME,LABEL,PARTLABEL,FSTYPE,SIZE,MOUNTPOINT
    if [ "$SETUP_MODE" = "1" ]; then
      ls /mnt/boot/EFI/BOOT/ 2>/dev/null && echo "[INFO] efi loader exists" || echo "[WARN] efi loader missing"
    else
      ls /mnt/boot/grub/grub.cfg 2>/dev/null && echo "[INFO] grub.cfg exists" || echo "[WARN] grub.cfg missing"
    fi

    if [ "$SEALED" = "1" ]; then
      show_recovery_key
    fi

    echo "[INFO] install complete rebooting"
    ${sleep} 5
    ${pkgs.systemd}/bin/systemctl reboot
  '';
in
{
  options.services.csfx-autoinstall = {
    enable = lib.mkEnableOption "CSFX automated disk installer";

    disk = lib.mkOption {
      type = lib.types.str;
      default = "/dev/sda";
      description = "Target disk for installation";
    };
  };

  config = lib.mkIf cfg.enable {
    boot = {
      consoleLogLevel = 0;
      kernelParams = [ "systemd.show_status=false" ];
    };

    systemd.services.csfx-autoinstall = {
      description = "CSFX automated disk installer";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "local-fs.target" ];
      conflicts = [ "shutdown.target" "getty@tty1.service" "autovt@tty1.service" ];

      environment = {
        PATH = lib.mkForce (lib.concatStringsSep ":" [
          "${pkgs.nix}/bin"
          "${pkgs.coreutils}/bin"
          "${pkgs.util-linux}/bin"
          "${pkgs.parted}/bin"
          "${pkgs.dosfstools}/bin"
          "${pkgs.e2fsprogs}/bin"
          "${pkgs.systemd}/bin"
          "${pkgs.grub2}/bin"
          "${pkgs.nixos-install-tools}/bin"
          "${pkgs.gnused}/bin"
          "${pkgs.gnugrep}/bin"
        ]);
        TERM = "linux";
        NEWT_COLORS = lib.concatStringsSep ";" [
          "root=white,black"
          "window=white,black"
          "border=white,black"
          "shadow=black,black"
          "title=white,black"
          "textbox=white,black"
          "button=black,white"
          "actbutton=black,cyan"
          "compactbutton=white,black"
          "roottext=white,black"
          "emptyscale=,black"
          "fullscale=,white"
        ];
      };

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = installScript;
        User = "root";
        Restart = "on-failure";
        RestartSec = "5s";
        StandardInput = "tty-force";
        TTYPath = "/dev/tty1";
        TTYReset = true;
        TTYVHangup = true;
        StandardOutput = "journal+console";
        StandardError = "journal+console";
      };
    };
  };
}
