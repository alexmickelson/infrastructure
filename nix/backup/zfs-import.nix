{
  config,
  pkgs,
  lib,
  ...
}:

let
  pools = [ "backup" ];
  importUnit = p: "zpool-import-${p}.service";
  importUnits = map importUnit pools;
  zpool = "${config.boot.zfs.package}/bin/zpool";
in
{
  systemd.services =
    (lib.listToAttrs (
      map (
        p:
        lib.nameValuePair "zpool-import-${p}" {
          description = "Import ZFS pool ${p}";
          wantedBy = [ "multi-user.target" ];
          after = [
            "systemd-udev-settle.service"
            "local-fs.target"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "90s";
            TimeoutStopSec = "15s";
            ExecStart = pkgs.writeShellScript "import-${p}" ''
              ${zpool} list -H ${p} >/dev/null 2>&1 && exit 0
              exec ${zpool} import -d /dev/disk/by-id ${p}
            '';
          };
        }
      ) pools
    ))
    // {
      sanoid.wants = importUnits;
      sanoid.after = importUnits;
      "forgejo-runner-backup".wants = importUnits;
      "forgejo-runner-backup".after = importUnits;
    };
}
