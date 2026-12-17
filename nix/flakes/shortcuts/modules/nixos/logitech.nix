{
  config,
  lib,
  pkgs,
  ...
}:
let
  mice = [
    {
      name = "Wireless Mouse MX Master 3";
      cid = 195;
    }
    {
      name = "MX Master 4";
      cid = 416;
    }
  ];

  logitechHidraw = [
    ''SUBSYSTEM=="hidraw", ATTRS{idVendor}=="046d"''
    ''SUBSYSTEM=="hidraw", KERNELS=="0005:046D:*"''
  ];
in
{
  config = lib.mkIf config.shortcuts.logitech {
    services.logiops = {
      enable = true;
      config = {
        io_timeout = 3000.0;
        devices = map (mouse: {
          inherit (mouse) name;
          hiresscroll = {
            hires = false;
            invert = false;
            target = false;
          };
          buttons = [
            {
              inherit (mouse) cid;
              action = {
                type = "Keypress";
                keys = [ "KEY_LEFTMETA" ];
              };
            }
          ];
        }) mice;
      };
    };

    systemd.services.logid-hidraw-reconnect = {
      description = "Restart logid after a Logitech HID node appears";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = [
          "${pkgs.coreutils}/bin/sleep 5"
          "${config.systemd.package}/bin/systemctl --no-block try-restart logid.service"
        ];
      };
    };

    services.udev.extraRules = lib.concatMapStringsSep "\n" (
      match:
      ''ACTION=="add", ${match}, TAG+="systemd", ENV{SYSTEMD_WANTS}+="logid-hidraw-reconnect.service"''
    ) logitechHidraw;
  };
}
