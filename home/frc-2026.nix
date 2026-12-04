# FRC 2026 tools from frc-nix (season/2026) and a dedicated WPILib 2026 VS Code launcher
# with the vscode-wpilib extension installed in an isolated profile.
{ pkgs, frc-nix, ... }:
let
  system = pkgs.stdenv.hostPlatform.system;
  frcPkgs = frc-nix.packages.${system};

  wpilibVscode2026 = pkgs.writeShellApplication {
    name = "wpilibcode2026";
    text = ''
      user_data_dir="$HOME/.config/WPILib-VSCode-2026"
      extensions_dir="$HOME/.local/share/wpilib-vscode-2026/extensions"
      mkdir -p "$user_data_dir" "$extensions_dir"

      # Copy vscode-wpilib with writable permissions (u+w) rather than symlinking into
      # /nix/store: Project Creator copies template directories preserving mode bits, so
      # 0555 store directories cause EACCES when populating src/main/{cpp,include}.
      ext_src="${frcPkgs.vscode-wpilib}/share/vscode/extensions"
      stamp="$extensions_dir/.vscode-wpilib-store-path"
      if [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$ext_src" ]; then
        for existing in "$extensions_dir"/wpilibsuite.vscode-wpilib-*; do
          if [ -e "$existing" ] || [ -L "$existing" ]; then
            chmod -R u+w "$existing" 2>/dev/null || true
            rm -rf "$existing"
          fi
        done
        for ext in "$ext_src"/*; do
          dest="$extensions_dir/$(basename "$ext")"
          cp -r "$ext" "$dest"
          chmod -R u+w "$dest"
        done
        printf '%s\n' "$ext_src" > "$stamp"
      fi

      exec "${pkgs.vscode}/bin/code" \
        --user-data-dir "$user_data_dir" \
        --extensions-dir "$extensions_dir" \
        "$@"
    '';
  };
in
{
  home.packages = [
    # WPILib 2026 tools
    frcPkgs.datalogtool
    frcPkgs.glass
    frcPkgs.outlineviewer
    frcPkgs.pathweaver
    frcPkgs.roborioteamnumbersetter
    frcPkgs.robotbuilder
    frcPkgs.shuffleboard
    frcPkgs.smartdashboard
    frcPkgs.sysid
    frcPkgs.wpical
    frcPkgs.wpilib-utility

    # 3rd-party FRC 2026 tools
    frcPkgs.advantagescope
    frcPkgs.choreo
    frcPkgs.elastic-dashboard
    frcPkgs.pathplanner

    # Dedicated WPILib 2026 VS Code launcher
    wpilibVscode2026
  ];

  xdg.desktopEntries.wpilibcode2026 = {
    name = "WPILib VS Code 2026";
    comment = "Visual Studio Code with WPILib 2026 extension";
    exec = "wpilibcode2026 %F";
    icon = "${frc-nix}/pkgs/wpilib/wpilib_logo.svg";
    categories = [ "Development" "IDE" ];
    terminal = false;
  };
}
