{ stockKernel ? false }:

{
  modulesOf = system: system._module.args.modules;
  versionsOf = system: system._module.specialArgs.versions;

  host = { lib, pkgs, ... }: {
    networking.hostName = lib.mkForce "machine";
    environment.systemPackages = [
      pkgs.curl
      pkgs.etcd
      pkgs.jq
      pkgs.openssl
      pkgs.postgresql_16
      (pkgs.writeShellScriptBin "csfx-pki-isolation" (builtins.readFile ../pki-isolation.sh))
      (pkgs.writeShellScriptBin "csfx-ssh-trust-isolation" (builtins.readFile ../ssh-trust-isolation.sh))
      pkgs.socat
    ];

    virtualisation = {
      memorySize = 4096;
      cores = 2;
      emptyDiskImages = [ 2048 ];
      useBootLoader = true;
      useEFIBoot = true;
    };

    boot = {
      kernelPatches = lib.mkIf stockKernel (lib.mkForce [ ]);
      loader = {
        grub.enable = lib.mkForce false;
        systemd-boot.enable = lib.mkForce true;
        efi.canTouchEfiVariables = lib.mkForce true;
      };
    };

    services = {
      csfx-setup.dataPart = lib.mkForce "/dev/vdb";
      csfx-agent = {
        enableFirecracker = lib.mkForce false;
        enableQemu = lib.mkForce false;
      };
    };
  };

  checks = ''
    STOCK_KERNEL = ${if stockKernel then "True" else "False"}
  '' + builtins.readFile ./checks.py;
}
