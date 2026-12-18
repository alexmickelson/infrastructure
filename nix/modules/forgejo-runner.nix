{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.alex-forgejo-runner;
in
{
  options.services.alex-forgejo-runner = {
    instance = lib.mkOption {
      type = lib.types.str;
      default = "infrastructure";
    };
    configFile = lib.mkOption {
      type = lib.types.str;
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
    users.users.forgejo-runner = {
      isNormalUser = true;
      description = "Forgejo Actions Runner";
      home = "/home/forgejo-runner";
      createHome = true;
      group = "forgejo-runner";
      extraGroups = cfg.extraGroups;
      packages = with pkgs; [
        kubernetes-helm
        nodejs_24
        openssl
        gettext
        sanoid
        mbuffer
        lzop
        pv
      ];
      shell = pkgs.bash;
    };

    users.groups.forgejo-runner = { };

    security.sudo.extraRules = [
      {
        users = [ "forgejo-runner" ];
        commands = [
          {
            command = "/run/current-system/sw/bin/nix-collect-garbage";
            options = [
              "NOPASSWD"
              "SETENV"
            ];
          }
        ];
      }
    ];

    system.activationScripts.zfs-delegate-forgejo-runner = {
      text =
        let
          poolNames = cfg.zfsPools;
          permissions = "compression,create,destroy,mount,mountpoint,receive,rollback,send,snapshot,hold";
        in
        ''
          ${lib.concatMapStringsSep "\n" (
            pool: "${pkgs.zfs}/bin/zfs allow -u forgejo-runner ${permissions} ${pool} || true"
          ) poolNames}
        '';
      deps = [ ];
    };

    systemd.services."forgejo-runner-${cfg.instance}" = {
      description = "Forgejo Actions Runner";
      after = [
        "network-online.target"
        "docker.service"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      path = [
        pkgs.sudo
        pkgs.coreutils
      ]
      ++ cfg.hostPackages;

      environment = {
        HOME = "/home/forgejo-runner";
        PATH = lib.mkForce "/run/wrappers/bin:/etc/profiles/per-user/forgejo-runner/bin:/run/current-system/sw/bin";
        NIX_PATH = "nixpkgs=${pkgs.path}";
      };

      serviceConfig = {
        ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner daemon --config ${cfg.configFile}";
        WorkingDirectory = "/var/lib/forgejo-runner/${cfg.instance}";
        User = "forgejo-runner";
        Group = "forgejo-runner";
        Restart = "always";
        RestartSec = 5;

        DynamicUser = false;
        PrivateDevices = false;
        PrivateMounts = false;
        PrivateTmp = false;
        PrivateUsers = false;
        ProtectClock = false;
        ProtectControlGroups = false;
        ProtectHome = false;
        ProtectHostname = false;
        ProtectKernelLogs = false;
        ProtectKernelModules = false;
        ProtectKernelTunables = false;
        ProtectProc = "default";
        ProtectSystem = false;
        NoNewPrivileges = false;
        RestrictNamespaces = false;
        RestrictRealtime = false;
        RestrictSUIDSGID = false;
        RemoveIPC = false;
        LockPersonality = false;
        SystemCallFilter = [ ];
        RestrictAddressFamilies = [ ];
        ReadWritePaths = [ ];
        BindReadOnlyPaths = [ ];

        DeviceAllow = [ "/dev/zfs rw" ];
        DevicePolicy = "auto";
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/forgejo-runner 0755 forgejo-runner forgejo-runner -"
      "d /var/lib/forgejo-runner/${cfg.instance} 0750 forgejo-runner forgejo-runner -"
    ];
  };
}
