{ lib, options, ... }:

{
  config = lib.mkMerge [
    {
      system.nixos.distroName = "CSFX";
      boot.loader.grub.splashImage = ./boot-background.png;
    }
    (lib.optionalAttrs (options ? isoImage) {
      isoImage = {
        grubTheme = null;
        efiSplashImage = ./iso-efi-background.png;
        splashImage = ./iso-bios-background.png;
      };
    })
  ];
}
