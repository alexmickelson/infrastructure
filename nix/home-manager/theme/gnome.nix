{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.wallpaperTheme.gnome;

  gnomeAccent = pkgs.writeShellApplication {
    name = "gnome-accent";
    runtimeInputs = [
      pkgs.gawk
      pkgs.glib
      pkgs.gnused
    ];
    text = builtins.readFile ./gnome-accent.sh;
  };

  wallpaperApplyGnome = pkgs.writeShellApplication {
    name = "wallpaper-apply-gnome";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.glib
      gnomeAccent
    ];
    text = builtins.readFile ./wallpaper-apply-gnome.sh;
  };
in
{
  options.wallpaperTheme.gnome = {
    enable = lib.mkEnableOption "applying the wallpaper and accent color on GNOME";

    accentPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      internal = true;
      description = "Derives the shell accent color from the generated GTK palette.";
    };
  };

  config = lib.mkIf (config.wallpaperTheme.enable && cfg.enable) {
    home.packages = [
      gnomeAccent
      wallpaperApplyGnome
    ];

    wallpaperTheme.gnome.accentPackage = gnomeAccent;

    xdg.dataFile."nautilus/scripts/Set Wallpaper" = {
      executable = true;
      text = builtins.readFile ./nautilus-set-wallpaper.sh;
    };
  };
}
