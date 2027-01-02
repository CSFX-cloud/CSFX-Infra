{
  description = "CSFX Infrastructure — NixOS configurations for control plane and worker nodes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    pre-commit-hooks.url = "github:cachix/git-hooks.nix";
    pre-commit-hooks.inputs.nixpkgs.follows = "nixpkgs";
    csfx-prev.url = "github:CSFX-cloud/CSFX-Infra";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pre-commit.follows = "pre-commit-hooks";
    };
  };

  outputs = { self, nixpkgs, pre-commit-hooks, csfx-prev, lanzaboote }:
    let
      versions = import ./versions.nix;
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      mkSystem = { system, modules, extraSpecialArgs ? { } }:
        nixpkgs.lib.nixosSystem {
          inherit system modules;
          specialArgs = { inherit versions; } // extraSpecialArgs;
        };

      nodeModules = [
        self.nixosModules.csfx-agent
        self.nixosModules.csfx-cp
        self.nixosModules.csfx-garage
        self.nixosModules.csfx-setup
        self.nixosModules.csfx-cluster
        self.nixosModules.csfx-openbao
        self.nixosModules.csfx-ingress
        self.nixosModules.csfx-console
        self.nixosModules.csfx-hardening
        self.nixosModules.csfx-sealed-boot
        lanzaboote.nixosModules.lanzaboote
        self.nixosModules.csfx-binary-cache
        self.nixosModules.csfx-registry-mirror
        self.nixosModules.csfx-site-registry
        self.nixosModules.update-units
        self.nixosModules.csfx-branding
      ];

      nodeConfig = _: {
        system.stateVersion = "25.05";

        console.keyMap = "de";
        services.qemuGuest.enable = true;

        networking.nameservers = [ "1.1.1.1" "9.9.9.9" ];

        fileSystems."/" = { device = "/dev/disk/by-label/nixos"; fsType = "ext4"; autoResize = true; };
        fileSystems."/boot" = { device = "/dev/disk/by-label/boot"; fsType = "vfat"; options = [ "umask=0077" ]; };
        swapDevices = [ ];

        boot = {
          growPartition = true;
          initrd.availableKernelModules = [
            "virtio_pci"
            "virtio_blk"
            "virtio_net"
            "virtio_scsi"
            "ahci"
            "sd_mod"
            "xhci_pci"
            "usb_storage"
            "nvme"
          ];
          loader = {
            grub = {
              enable = true;
              efiSupport = true;
              efiInstallAsRemovable = true;
              device = "nodev";
              useOSProber = false;
            };
            efi.efiSysMountPoint = "/boot";
          };
        };

        services = {
          csfx-agent = {
            enable = true;
            gatewayUrl = "https://localhost:8000";
            enableSsh = true;
            enableFirecracker = true;
            enableQemu = true;
            registryMirror = "localhost:5050";
          };
          csfx-cp = {
            enable = true;
            dbUrl = "";
          };
          csfx-setup = {
            enable = true;
            dataPart = "/dev/disk/by-label/csfx-data";
          };
          csfx-cluster.enable = true;
          csfx-openbao.enable = true;
          csfx-console.enable = true;
          csfx-hardening.enable = true;
          csfx-sealed-boot.enable = true;
          csfx-garage.enable = true;
          csfx-binary-cache.enable = true;
          csfx-registry-mirror.enable = true;
          csfx-site-registry.enable = true;
          csfx-update-units = {
            enable = true;
            releasePublicKeys = [ "csfx-release-1:SFHA8h6f60v46q2OBnle4lkyOoMc/SEF+Y/0hhs28zE=" ];
            releaseOfflinePublicKeys = [ "csfx-release-offline-1:LV+PQShy69WvQ8bEvGKXlRgEeHtqrnLP2hlPx0ITEEw=" ];
          };
        };
      };

      isoConfig = _installedSys: isoFileName: { lib, ... }: {
        system.stateVersion = "25.05";
        console.keyMap = "de";
        services.qemuGuest.enable = true;
        services.csfx-autoinstall = {
          enable = true;
          disk = "auto";
        };
        image.fileName = lib.mkForce isoFileName;
      };
    in
    {
      checks.${system} = {
        pre-commit = pre-commit-hooks.lib.${system}.run {
          src = ./.;
          hooks = {
            nixpkgs-fmt.enable = true;
            statix.enable = true;
            deadnix.enable = true;
          };
        };

        upgrade-n1-to-n = import ./tests/upgrade.nix {
          inherit pkgs;
          previous = csfx-prev.nixosConfigurations.csfx-node;
          current = self.nixosConfigurations.csfx-node;
        };

        upgrade-n1-to-n-stock-kernel = import ./tests/upgrade.nix {
          inherit pkgs;
          previous = csfx-prev.nixosConfigurations.csfx-node;
          current = self.nixosConfigurations.csfx-node;
          stockKernel = true;
        };

        fresh-install = import ./tests/fresh-install.nix {
          inherit pkgs;
          node = self.nixosConfigurations.csfx-node;
        };

        fresh-install-stock-kernel = import ./tests/fresh-install.nix {
          inherit pkgs;
          node = self.nixosConfigurations.csfx-node;
          stockKernel = true;
        };
      };

      checks.aarch64-linux.fresh-install = import ./tests/fresh-install.nix {
        pkgs = nixpkgs.legacyPackages.aarch64-linux;
        node = self.nixosConfigurations.csfx-node-arm64;
      };

      devShells.${system}.default = pkgs.mkShell {
        inherit (self.checks.${system}.pre-commit) shellHook;
        packages = [ pkgs.nixpkgs-fmt pkgs.statix pkgs.deadnix ];
      };

      nixosModules = {
        csfx-agent = import ./modules/agent/csfx-agent.nix;
        csfx-cp = import ./modules/control-plane/csfx-cp.nix;
        csfx-garage = import ./modules/storage/csfx-garage.nix;
        csfx-binary-cache = import ./modules/registry/csfx-binary-cache.nix;
        csfx-registry-mirror = import ./modules/registry/csfx-registry-mirror.nix;
        csfx-site-registry = import ./modules/registry/csfx-site-registry.nix;
        csfx-setup = import ./modules/node/csfx-setup.nix;
        csfx-cluster = import ./modules/cluster/csfx-cluster.nix;
        csfx-openbao = import ./modules/cluster/csfx-openbao.nix;
        csfx-ingress = import ./modules/control-plane/csfx-ingress.nix;
        csfx-console = import ./modules/node/csfx-console.nix;
        csfx-hardening = import ./modules/node/csfx-hardening.nix;
        csfx-sealed-boot = import ./modules/node/csfx-sealed-boot.nix;
        csfx-autoinstall = import ./modules/node/csfx-autoinstall.nix;
        update-units = import ./modules/update/update-units.nix;
        csfx-branding = import ./modules/branding/csfx-branding.nix;
      };

      nixosConfigurations = {
        csfx-node = mkSystem {
          system = "x86_64-linux";
          modules = nodeModules ++ [ nodeConfig ];
        };

        csfx-node-arm64 = mkSystem {
          system = "aarch64-linux";
          modules = nodeModules ++ [ nodeConfig ];
        };

        csfx-node-iso = mkSystem {
          system = "x86_64-linux";
          extraSpecialArgs = {
            installedSystem = self.nixosConfigurations.csfx-node;
          };
          modules = [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            self.nixosModules.csfx-autoinstall
            self.nixosModules.csfx-branding
            (isoConfig self.nixosConfigurations.csfx-node "csfx-node.iso")
          ];
        };

        csfx-node-iso-arm64 = mkSystem {
          system = "aarch64-linux";
          extraSpecialArgs = {
            installedSystem = self.nixosConfigurations.csfx-node-arm64;
          };
          modules = [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            self.nixosModules.csfx-autoinstall
            self.nixosModules.csfx-branding
            (isoConfig self.nixosConfigurations.csfx-node-arm64 "csfx-node-arm64.iso")
          ];
        };
      };
    };
}
