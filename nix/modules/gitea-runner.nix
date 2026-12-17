{ config, pkgs, lib, ... }:
let
  cfg = config.services.alex-forgejo-runner;
in
{
  options.services.alex-forgejo-runner = {
    instance = lib.mkOption {
      type = lib.types.str;
      default = "infrastructure";
    };
    runnerName = lib.mkOption {
      type = lib.types.str;
      default = "infrastructure-runner";
    };
    tokenFile = lib.mkOption {
      type = lib.types.str;
      default = "/data/runner/gitea-infrastructure-token.txt";
    };
    labels = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "self-hosted"
        "home-server"
        "self-hosted:host"
        "home-server:host"
        "native:host"
      ];
    };
    zfsPools = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "data-ssd"
        "backup"
      ];
    };
    extraGroups = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "docker" ];
    };
    hostPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = with pkgs; [
        bashNonInteractive
        bash
        coreutils
        docker
        git
        git-secret
        zfs
        sanoid
        mbuffer
        lzop
        kubectl
        kubernetes-helm
        curl
        nodejs_24
        openssl
        gettext
      ];
    };
  };

  config = {
  services.gitea-actions-runner = {
    instances.${cfg.instance} = {
      enable = true;
      name = cfg.runnerName;
      url = "https://git.alexmickelson.guru";
      tokenFile = cfg.tokenFile;
      labels = cfg.labels;
      hostPackages = cfg.hostPackages;
      settings = {
        container = { 
          enabled = false;
        };
        runner = {
          capacity = 5;
        };
      };
    };
  };

  users.users.gitea-runner = {
    isNormalUser = true;
    description = "Gitea Actions Runner";
    home = "/home/gitea-runner";
    createHome = true;
    group = "gitea-runner";
    extraGroups = cfg.extraGroups;
    packages = with pkgs; [
      kubernetes-helm
      nodejs_24
      openssl
      gettext
    ];
    shell = pkgs.bash;
  };

  users.groups.gitea-runner = { };

  security.sudo.extraRules = [
    {
      users = [ "gitea-runner" ];
      commands = [
        {
          command = "/run/current-system/sw/bin/nix-collect-garbage";
          options = [ "NOPASSWD" "SETENV" ];
        }
      ];
    }
  ];

  system.activationScripts.zfs-delegate-gitea-runner = {
    text = 
      let
        poolNames = cfg.zfsPools;
        permissions = "compression,create,destroy,mount,mountpoint,receive,rollback,send,snapshot,hold";
      in
      ''
        ${lib.concatMapStringsSep "\n" (pool: 
          "${pkgs.zfs}/bin/zfs allow -u gitea-runner ${permissions} ${pool} || true"
        ) poolNames}
      '';
    deps = [ ];
  };

  systemd.services."gitea-runner-${cfg.instance}" = {
  serviceConfig = {
    WorkingDirectory = lib.mkForce "/var/lib/gitea-runner/${cfg.instance}";
    
    User = lib.mkForce "gitea-runner";
    Group = lib.mkForce "gitea-runner";
    
    Environment = lib.mkForce [
      "PATH=/run/wrappers/bin:/etc/profiles/per-user/gitea-runner/bin:/run/current-system/sw/bin"
      "NIX_PATH=nixpkgs=${pkgs.path}"
    ];
    
    DynamicUser = lib.mkForce false;
    PrivateDevices = lib.mkForce false;
    PrivateMounts = lib.mkForce false;
    PrivateTmp = lib.mkForce false;
    PrivateUsers = lib.mkForce false;
    ProtectClock = lib.mkForce false;
    ProtectControlGroups = lib.mkForce false;
    ProtectHome = lib.mkForce false;
    ProtectHostname = lib.mkForce false;
    ProtectKernelLogs = lib.mkForce false;
    ProtectKernelModules = lib.mkForce false;
    ProtectKernelTunables = lib.mkForce false;
    ProtectProc = lib.mkForce "default";
    ProtectSystem = lib.mkForce false;
    NoNewPrivileges = lib.mkForce false;
    RestrictNamespaces = lib.mkForce false;
    RestrictRealtime = lib.mkForce false;
    RestrictSUIDSGID = lib.mkForce false;
    RemoveIPC = lib.mkForce false;
    LockPersonality = lib.mkForce false;
    SystemCallFilter = lib.mkForce [ ];
    RestrictAddressFamilies = lib.mkForce [ ];
    ReadWritePaths = lib.mkForce [ ];
    BindReadOnlyPaths = lib.mkForce [ ];
    
    DeviceAllow = lib.mkForce [ "/dev/zfs rw" ];
    DevicePolicy = lib.mkForce "auto";
    
    Restart = lib.mkForce "always";
  };

  path = [ pkgs.sudo ];
  };
  };
}
