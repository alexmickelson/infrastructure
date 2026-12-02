{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.wallpaperTheme;

  mkApp =
    name: script: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = builtins.readFile script;
    };

  withWallpaperDir = text: ''
    export WALLPAPER_DIR=${lib.escapeShellArg cfg.wallpaperDir}
    ${text}
  '';

  ghosttyReload = mkApp "ghostty-reload" ./ghostty-reload.sh [ pkgs.procps ];
  firefoxTheme = mkApp "firefox-theme" ./firefox-theme.sh [
    pkgs.coreutils
    pkgs.procps
  ];

  regenerateAppThemes = mkApp "regenerate-app-themes" ./regenerate-app-themes.sh [
    pkgs.coreutils
    pkgs.matugen
    ghosttyReload
    firefoxTheme
  ];

  wallpaperApply = mkApp "wallpaper-apply" ./wallpaper-apply.sh [ pkgs.coreutils ];

  wallpaperTheme = pkgs.writeShellApplication {
    name = "wallpaper-theme";
    runtimeInputs = [
      pkgs.coreutils
      regenerateAppThemes
      wallpaperApply
    ];
    text = withWallpaperDir (builtins.readFile ./wallpaper-theme.sh);
  };

  wallpaperChoose = pkgs.writeShellApplication {
    name = "wallpaper-choose";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.zenity
      wallpaperTheme
    ];
    text = withWallpaperDir (builtins.readFile ./wallpaper-choose.sh);
  };

  wallpaperSync = mkApp "wallpaper-sync" ./wallpaper-sync.sh (
    [
      pkgs.coreutils
      pkgs.glib
      regenerateAppThemes
    ]
    ++ lib.optional (cfg.gnome.accentPackage != null) cfg.gnome.accentPackage
  );
in
{
  imports = [
    ./gnome.nix
    ./kde.nix
    ./cosmic.nix
  ];

  options.wallpaperTheme = {
    enable = lib.mkEnableOption "wallpaper-driven theming across desktops";

    wallpaperDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/Documents/wallpaper";
      description = "Directory searched when wallpaper-theme is given a bare filename.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      pkgs.matugen
      ghosttyReload
      firefoxTheme
      regenerateAppThemes
      wallpaperApply
      wallpaperTheme
      wallpaperChoose
      wallpaperSync
    ];

    xdg.configFile = {
      "matugen/config.toml".source = ./matugen.toml;
      "matugen/templates".source = ./templates;
    };

    systemd.user.services.wallpaper-theme = {
      Unit = {
        Description = "Apply the recorded wallpaper and generated theme";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service =
        {
          Type = "oneshot";
          ExecStart = "${wallpaperTheme}/bin/wallpaper-theme";
        }
        // lib.optionalAttrs cfg.gnome.enable {
          ExecStartPre = "${wallpaperSync}/bin/wallpaper-sync";
        };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    systemd.user.services.wallpaper-theme-sync = {
      Unit = {
        Description = "Follow the desktop wallpaper";
        After = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${wallpaperSync}/bin/wallpaper-sync";
      };
    };

    systemd.user.paths.wallpaper-theme = lib.mkIf cfg.gnome.enable {
      Unit.Description = "Watch the GNOME wallpaper for changes";
      Path = {
        PathChanged = [ "%h/.config/background" ];
        PathModified = [ "%h/.config/dconf/user" ];
        Unit = "wallpaper-theme-sync.service";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
