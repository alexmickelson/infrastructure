{ pkgs, ... }:

{
  imports = [ ../modules/forgejo-runner.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;
  boot.zfs.extraPools = [ "backup" ];

  networking.hostName = "backup";
  networking.hostId = "28661dba";
  networking.networkmanager.enable = true;

  services.xserver.enable = true;
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  time.timeZone = "America/Denver";
  i18n.defaultLocale = "en_US.UTF-8";

  users.users.alex = {
    isNormalUser = true;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    packages = with pkgs; [
      vim
      git
      ripgrep
    ];
    shell = pkgs.fish;
  };

  programs.fish.enable = true;
  environment.systemPackages = [ pkgs.zfs ];

  services.sanoid = {
    enable = true;
    templates.offsite = {
      daily = 7;
      monthly = 6;
      autoprune = true;
      autosnap = false;
    };
    datasets."backup/data".useTemplate = [ "offsite" ];
    datasets."backup/media".useTemplate = [ "offsite" ];
  };

  services.alex-forgejo-runner = {
    instance = "backup";
    runnerName = "backup-runner";
    tokenFile = "/var/lib/forgejo-runner/forgejo-backup-token.txt";
    labels = [
      "backup-server"
      "backup-server:host"
    ];
    zfsPools = [ "backup" ];
    extraGroups = [ ];
    hostPackages = with pkgs; [
      bashNonInteractive
      bash
      coreutils
      git
      zfs
      sanoid
      mbuffer
      lzop
      openssh
      curl
    ];
  };
  services.openssh.enable = true;
  services.tailscale.enable = true;

  system.stateVersion = "26.05";
}
