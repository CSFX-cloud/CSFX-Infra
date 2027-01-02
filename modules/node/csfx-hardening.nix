{ config, lib, pkgs, ... }:

let
  cfg = config.services.csfx-hardening;
in
{
  options.services.csfx-hardening = {
    enable = lib.mkEnableOption "kernel hardening: no unprivileged bpf, hidden kernel pointers, no kexec, integrity lockdown, module loading locked after boot";
  };

  config = lib.mkIf cfg.enable {
    security = {
      lockKernelModules = true;
      protectKernelImage = true;
      lsm = [ "lockdown" ];
    };

    boot = {
      kernelParams = [ "lockdown=integrity" ];

      kernelPatches = [
        {
          name = "csfx-lockdown";
          patch = null;
          structuredExtraConfig = with lib.kernel; {
            SECURITY_LOCKDOWN_LSM = lib.mkForce yes;
            MODULE_SIG = lib.mkForce yes;
            MODULE_SIG_ALL = yes;
            MODULE_SIG_SHA512 = yes;
          };
        }
      ];

      kernel.sysctl = {
        "kernel.unprivileged_bpf_disabled" = 1;
        "net.core.bpf_jit_harden" = 2;
        "kernel.kptr_restrict" = 2;
        "kernel.dmesg_restrict" = 1;
        "kernel.perf_event_paranoid" = 2;
        "kernel.yama.ptrace_scope" = 1;
        "kernel.sysrq" = 0;
        "dev.tty.ldisc_autoload" = 0;
        "fs.protected_fifos" = 2;
        "fs.protected_regular" = 2;
        "fs.suid_dumpable" = 0;
      };
    };

    systemd.services.systemd-modules-load.serviceConfig.ExecCondition =
      "${pkgs.gnugrep}/bin/grep -qx 0 /proc/sys/kernel/modules_disabled";
  };
}
