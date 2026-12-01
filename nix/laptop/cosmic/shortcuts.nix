{ config, lib, ... }:
let
  shortcutsDir = "${config.xdg.configHome}/cosmic/com.system76.CosmicSettings.Shortcuts/v1";

  seeds = {
    custom = ./shortcuts-custom.ron;
    system_actions = ./shortcuts-system-actions.ron;
  };
in
{
  home.activation.cosmicShortcuts = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    ''
      run mkdir -p ${lib.escapeShellArg shortcutsDir}
    ''
    + lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: source:
        ''
          run install -m 0644 ${source} ${lib.escapeShellArg "${shortcutsDir}/${name}"}
        ''
      ) seeds
    )
  );
}
