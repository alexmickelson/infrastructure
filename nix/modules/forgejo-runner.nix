{ config, pkgs, lib, ... }:
let
  cfg = config.services.alex-forgejo-runner;

  settingsFormat = pkgs.formats.yaml { };
  generatedConfig = settingsFormat.generate "forgejo-runner-${cfg.instance}.yaml" {
    container.enabled = false;
    runner.capacity = 5;
  };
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
    configFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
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
            options = [ "NOPASSWD" "SETENV" ];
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
      ] ++ cfg.hostPackages;

      environment = {
        HOME = "/home/forgejo-runner";
        PATH = lib.mkForce "/run/wrappers/bin:/etc/profiles/per-user/forgejo-runner/bin:/run/current-system/sw/bin";
        NIX_PATH = "nixpkgs=${pkgs.path}";
      };

      serviceConfig = {
        ExecStartPre = lib.optional (cfg.configFile == null) (
          pkgs.writeShellScript "forgejo-register-runner-${cfg.instance}" ''
            INSTANCE_DIR=/var/lib/forgejo-runner/${cfg.instance}
            mkdir -vp "$INSTANCE_DIR"
            cd "$INSTANCE_DIR"

            TOKEN="$(cat "$CREDENTIALS_DIRECTORY/token")"
            TOKEN="''${TOKEN#TOKEN=}"
            TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
            export TOKEN_HASH_CURRENT="$(printf '%s' "$TOKEN" | sha256sum | cut -d' ' -f1)"
            export TOKEN_HASH_STORED="$(cat "$INSTANCE_DIR/.token-hash" 2>/dev/null || echo "")"
            export LABELS_WANTED="$(printf '%s\n' ${lib.concatMapStringsSep " " (label: lib.escapeShellArg label) cfg.labels} | sort)"
            export LABELS_CURRENT="$(cat "$INSTANCE_DIR/.labels" 2>/dev/null || echo 0)"

            if [ ! -e "$INSTANCE_DIR/.runner" ] || [ "$LABELS_WANTED" != "$LABELS_CURRENT" ] || [ "$TOKEN_HASH_CURRENT" != "$TOKEN_HASH_STORED" ]; then
              rm -v "$INSTANCE_DIR/.runner" || true

              ${pkgs.forgejo-runner}/bin/forgejo-runner register --no-interactive \
                --instance https://git.alexmickelson.guru \
                --token "$TOKEN" \
                --name ${lib.escapeShellArg cfg.runnerName} \
                --labels ${lib.escapeShellArg (lib.concatStringsSep "," cfg.labels)} \
                --config ${generatedConfig}

              printf '%s' "$TOKEN_HASH_CURRENT" > "$INSTANCE_DIR/.token-hash"
              echo "$LABELS_WANTED" > "$INSTANCE_DIR/.labels"
            fi
          ''
        );

        ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner daemon --config ${
          if cfg.configFile != null then cfg.configFile else generatedConfig
        }";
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

        LoadCredential = lib.optional (cfg.configFile == null) "token:${cfg.tokenFile}";
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/forgejo-runner 0755 forgejo-runner forgejo-runner -"
      "d /var/lib/forgejo-runner/${cfg.instance} 0750 forgejo-runner forgejo-runner -"
    ];
  };
}
