{
  pkgs,
  inputs,
  lib,
  ...
}:
let
  myNeovimFlake = inputs.neovim;
  neovimPackages = myNeovimFlake.packages.${pkgs.stdenv.hostPlatform.system};
  neovimPackage = neovimPackages.neovim;
  # neovimPackage = neovimPackages.follow-system-style;
  neovimTools = neovimPackages.tools;
  piSandboxed = inputs.pi-sandboxed.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = [
    ./fish.home.nix
    ../home-manager/theme
  ];

  wallpaperTheme.enable = true;

  customFish = {
    bluetuiAliases = true;
    dotnetPackage =
      with pkgs.dotnetCorePackages;
      combinePackages [
        sdk_8_0
        sdk_9_0
      ];
    bitwardenSshAgent = true;
    abbreviations = {
      k = "kubectl";
      ks = "k9s";
      g = "git";
      gp = "git push";
      gs = "git status";
      gm = {
        setCursor = true;
        expansion = ''git commit -m "%"'';
      };
    };
  };
  home.packages = with pkgs; [
    lima
    k9s
    jwt-cli
    fish
    kubectl
    lazydocker
    btop
    nix-index
    usbutils
    mbuffer
    lzop
    lsof
    vim
    htop
    iputils
    python312
    gcc
    gnumake
    dig
    pciutils
    uv
    openssl
    bluetui

    nerd-fonts.fira-code
    nerd-fonts.droid-sans-mono
    kubernetes-helm
    ghostty
    pnpm
    ffmpeg
    gh
    bluetui

    lazydocker
    pkgs.beamPackages.elixir
    elixir-ls
    inotify-tools
    watchman

    # codex
    neovimPackage
    neovimTools

    git
    gcc
    gnumake
    unzip
    tree-sitter
    xclip
    wl-clipboard
    curl
    wget
    ripgrep
    rustc
    cargo
    gzip
    fd

    argocd
    piSandboxed
    pi-coding-agent
    kdePackages.kcalc
    keymapp
    handy
  ];

  programs.direnv = {
    enable = true;
  };
  programs.ghostty = {
    enable = true;
    enableFishIntegration = true;
    settings = {
      window-inherit-working-directory = "false";
      # window-decoration = false;
      window-decoration = "server";
      config-file = "~/.config/ghostty/colors";
      # font-size = 14;
      window-height = 30;
      window-width = 100;
      background-opacity = 0.9;
      background-opacity-cells = true;
      background-blur = true;
      window-padding-y = 2;
      clipboard-read = "allow";
      clipboard-write = "allow";
      shell-integration-features = "ssh-terminfo";
      # shell-integration = "detect";
      keybind = [
        "ctrl+shift+equal=increase_font_size:1"
        "ctrl+numpad_add=increase_font_size:1"
        "ctrl+numpad_subtract=decrease_font_size:1"
      ];
    };
  };
  home.sessionVariables = {
    EDITOR = "vim";
  };

  # Overrides the system entry (same file id shadows it via XDG precedence) so
  # ghostty wins krunner's "terminal" search. The services runner scores the
  # query against Name (100), GenericName (50) and Keywords (25); equal scores
  # tie on the full query and are then broken by descending DisplayRole text,
  # which favors "Konsole" over "Ghostty". GenericName=Terminal evens the
  # score, Name starting with "Terminal" puts ghostty strictly above
  # (verified live: 4220 vs 2354). The X-TerminalArg* keys keep ghostty
  # usable as the xdg terminal.
  xdg.desktopEntries."com.mitchellh.ghostty" = {
    type = "Application";
    name = "Terminal (Ghostty)";
    genericName = "Terminal";
    comment = "A terminal emulator";
    exec = "ghostty --gtk-single-instance=true";
    icon = "com.mitchellh.ghostty";
    terminal = false;
    categories = [
      "System"
      "TerminalEmulator"
    ];
    startupNotify = true;
    settings = {
      StartupWMClass = "com.mitchellh.ghostty";
      Keywords = "terminal;tty;pty;";
      DBusActivatable = "true";
      X-KDE-Shortcuts = "Ctrl+Alt+T";
      X-TerminalArgExec = "-e";
      X-TerminalArgTitle = "--title=";
      X-TerminalArgAppId = "--class=";
      X-TerminalArgDir = "--working-directory=";
      X-TerminalArgHold = "--wait-after-command";
      X-GNOME-UsesNotifications = "true";
    };
    actions = {
      new-window = {
        name = "New Window";
        exec = "ghostty --gtk-single-instance=true";
      };
    };
  };

  fonts.fontconfig.enable = true;

  dconf.enable = true;
  dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

  gtk = {
    enable = true;
    gtk2.enable = false;
    theme = {
      name = "Adwaita-dark";
      package = pkgs.gnome-themes-extra;
    };
    gtk3.extraCss = "@import 'matugen.css';";
    gtk4.extraCss = "@import 'matugen.css';";
    gtk4.theme = null;
  };

  home.pointerCursor = {
    enable = true;
    name = "Adwaita";
    package = pkgs.adwaita-icon-theme;
    size = 24;
    gtk.enable = true;
    x11.enable = true;
  };

  home.file = {
    ".tmux.conf".source = ./tmux/tmux.conf;
    ".config/tmux/conf.d/10-copy-clipboard.conf".source = ./tmux/conf.d/10-copy-clipboard.conf;
    ".config/tmux/conf.d/20-terminal.conf".source = ./tmux/conf.d/20-terminal.conf;
    ".config/tmux/conf.d/30-status.conf".source = ./tmux/conf.d/30-status.conf;
    ".config/lazydocker/config.yml".text = ''
      gui:
        returnImmediately: true
        screenMode: "half"
    '';
    ".config/k9s/config.yaml".text = ''
      k9s:
        liveViewAutoRefresh: true
        screenDumpDir: /home/alex/.local/state/k9s/screen-dumps
        refreshRate: 2
        maxConnRetry: 5
        readOnly: false
        noExitOnCtrlC: false
        ui:
          enableMouse: false
          headless: false
          logoless: false
          crumbsless: false
          reactive: false
          noIcons: false
          defaultsToFullScreen: false
        skipLatestRevCheck: false
        disablePodCounting: false
        shellPod:
          image: busybox:1.35.0
          namespace: default
          limits:
            cpu: 100m
            memory: 100Mi
        imageScans:
          enable: false
          exclusions:
            namespaces: []
            labels: {}
        logger:
          tail: 1000
          buffer: 5000
          sinceSeconds: -1
          textWrap: false
          showTime: false
        thresholds:
          cpu:
            critical: 90
            warn: 70
          memory:
            critical: 90
            warn: 70
        namespace:
          lockFavorites: false
    '';
  };
}
