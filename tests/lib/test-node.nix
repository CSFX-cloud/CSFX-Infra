{ pkgs }:

{
  modulesOf = system: system._module.args.modules;
  versionsOf = system: system._module.specialArgs.versions;

  host = { lib, pkgs, ... }: {
    networking.hostName = lib.mkForce "machine";
    environment.systemPackages = [ pkgs.curl pkgs.etcd pkgs.jq pkgs.openssl ];

    virtualisation = {
      memorySize = 4096;
      cores = 2;
      emptyDiskImages = [ 2048 ];
      useBootLoader = true;
      useEFIBoot = true;
    };

    boot.loader = {
      grub.enable = lib.mkForce false;
      systemd-boot.enable = lib.mkForce true;
      efi.canTouchEfiVariables = lib.mkForce true;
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
    PKI_ISOLATION = "${pkgs.bash}/bin/bash ${../pki-isolation.sh}"
  '' + builtins.readFile ./checks.py;
}
